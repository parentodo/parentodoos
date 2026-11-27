import { spawnSync } from "node:child_process";
import { existsSync } from "node:fs";
import * as path from "node:path";
import type { ExtensionAPI } from "@code-yeongyu/senpi";

type GatePayload = {
	hook_event_name: "PreToolUse" | "PostToolUse" | "SessionStart";
	tool_name?: "Read" | "Write" | "Skill";
	session_id: string;
	cwd: string;
	source?: "compact";
	tool_input?: { file_path?: string; offset?: unknown; limit?: unknown; skill?: string };
};

type GateVerdict = { allowed: true } | { allowed: false; reason: string };

const GATE_PATH = path.join(".claude", "hooks", "poteto-playbook-gate.sh");

// Same rule as the script's gated_checkout: the nearest ancestor (or the folder itself) that ships the gate.
function findGate(from: string): string | undefined {
	let dir = path.resolve(from);
	for (;;) {
		const gate = path.join(dir, GATE_PATH);
		if (existsSync(gate)) {
			return gate;
		}
		const parent = path.dirname(dir);
		if (parent === dir) {
			return undefined;
		}
		dir = parent;
	}
}

function askGate(payload: GatePayload): GateVerdict {
	// A session started in a subfolder finds its checkout's gate; a file of no gated checkout stays open.
	const target = path.resolve(payload.cwd, payload.tool_input?.file_path || ".");
	const gate = findGate(payload.cwd) ?? findGate(path.dirname(target));
	if (!gate) {
		return { allowed: true };
	}
	const run = spawnSync("/bin/bash", [gate], { input: JSON.stringify(payload), encoding: "utf8" });
	if (run.status === 0) {
		return { allowed: true };
	}
	const fault = run.error ? run.error.message : run.signal ? `signal ${run.signal}` : `exit ${run.status}`;
	const reason =
		(run.stderr ?? "").trim() ||
		`POTETO PLAYBOOK GATE: Playbook check could not run: ${gate} gave no reason (${fault}). Fix: run 'git checkout -- .claude/hooks/poteto-playbook-gate.sh' in this checkout, then retry the same call.`;
	return { allowed: false, reason };
}

const POTETO_MODE_SKILL_COMMAND = /^\s*\/skill:(?:[\w.-]+:)?poteto-mode(?:\s|$)/;

export default function potetoPlaybookGate(pi: ExtensionAPI) {
	let cwd = process.cwd();

	pi.on("session_start", async (_event, ctx) => {
		cwd = ctx.cwd ?? process.cwd();
	});

	const payloadFor = (
		event: GatePayload["hook_event_name"],
		tool: GatePayload["tool_name"],
		sessionId: string,
		input?: GatePayload["tool_input"],
		source?: GatePayload["source"],
	): GatePayload => ({
		hook_event_name: event,
		tool_name: tool,
		session_id: `omo-${sessionId}`,
		cwd,
		source,
		tool_input: input,
	});

	const tell = (verdict: GateVerdict, ctx: { hasUI: boolean; ui: { notify(message: string, level: "warning"): void } }) => {
		if (!verdict.allowed && ctx.hasUI) {
			ctx.ui.notify(verdict.reason, "warning");
		}
	};

	pi.on("input", async (event, ctx) => {
		if (POTETO_MODE_SKILL_COMMAND.test(event.text)) {
			tell(askGate(payloadFor("PostToolUse", "Skill", ctx.sessionManager.getSessionId(), { skill: "poteto-mode" })), ctx);
		}
		return { action: "continue" };
	});

	pi.on("session_compact", async (event, ctx) => {
		if (event.accepted) {
			tell(askGate(payloadFor("SessionStart", undefined, ctx.sessionManager.getSessionId(), undefined, "compact")), ctx);
		}
		return undefined;
	});

	pi.on("tool_result", async (event, ctx) => {
		if (event.toolName !== "read" || event.isError === true) {
			return undefined;
		}
		const input = event.input as { path?: string; offset?: unknown; limit?: unknown } | undefined;
		if (!input?.path) {
			return undefined;
		}
		tell(askGate(payloadFor("PostToolUse", "Read", ctx.sessionManager.getSessionId(), { file_path: input.path, offset: input.offset, limit: input.limit })), ctx);
		return undefined;
	});

	pi.on("tool_call", async (event, ctx) => {
		if (event.toolName !== "write" && event.toolName !== "edit") {
			return undefined;
		}
		const input = event.input as { path?: string } | undefined;
		const verdict = askGate(payloadFor("PreToolUse", "Write", ctx.sessionManager.getSessionId(), { file_path: input?.path ?? "" }));
		if (verdict.allowed) {
			return undefined;
		}
		tell(verdict, ctx);
		return { block: true, reason: verdict.reason };
	});
}

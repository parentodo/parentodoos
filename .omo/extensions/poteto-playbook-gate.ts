/**
 * Poteto playbook gate, omo side (repo-local).
 *
 * An adapter with no rule of its own. It turns a senpi tool event into the hook payload that
 * .claude/hooks/poteto-playbook-gate.sh reads, spawns that script, and passes its answer on.
 * The script owns the state folder, the rule and the refusal text.
 *
 * - tool_result (read): tell the gate about the read.
 * - tool_call (write/edit): ask the gate, and block with its reason.
 *
 * The gate arms an agent on a skill load and voids its reads on a compaction. This file maps
 * neither, because no senpi event for them is known. Until they are mapped, an omo session is
 * never "loaded" and the gate refuses nothing here.
 *
 * It fails closed and has no off switch: a gate that cannot be spawned blocks the write.
 */

import { spawnSync } from "node:child_process";
import * as path from "node:path";
import type { ExtensionAPI } from "@code-yeongyu/senpi";

type GatePayload = {
	hook_event_name: "PreToolUse" | "PostToolUse";
	tool_name: "Read" | "Write";
	session_id: string;
	cwd: string;
	tool_input: { file_path: string; offset?: unknown; limit?: unknown };
};

type GateVerdict = { allowed: true } | { allowed: false; reason: string };

function askGate(payload: GatePayload): GateVerdict {
	const gate = path.join(payload.cwd, ".claude", "hooks", "poteto-playbook-gate.sh");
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

export default function potetoPlaybookGate(pi: ExtensionAPI) {
	let cwd = process.cwd();

	pi.on("session_start", async (_event, ctx) => {
		cwd = ctx.cwd ?? process.cwd();
	});

	// The "omo-" prefix keeps these actors apart from Claude Code sessions in the shared state folder.
	const payloadFor = (
		event: GatePayload["hook_event_name"],
		tool: GatePayload["tool_name"],
		sessionId: string,
		input: { path: string; offset?: unknown; limit?: unknown },
	): GatePayload => ({
		hook_event_name: event,
		tool_name: tool,
		session_id: `omo-${sessionId}`,
		cwd,
		tool_input: { file_path: input.path, offset: input.offset, limit: input.limit },
	});

	pi.on("tool_result", async (event, ctx) => {
		if (event.toolName !== "read" || event.isError === true) {
			return undefined;
		}
		const input = event.input as { path?: string; offset?: unknown; limit?: unknown } | undefined;
		if (!input?.path) {
			return undefined;
		}
		const verdict = askGate(payloadFor("PostToolUse", "Read", ctx.sessionManager.getSessionId(), { ...input, path: input.path }));
		if (!verdict.allowed && ctx.hasUI) {
			ctx.ui.notify(verdict.reason, "warning");
		}
		return undefined;
	});

	pi.on("tool_call", async (event, ctx) => {
		if (event.toolName !== "write" && event.toolName !== "edit") {
			return undefined;
		}
		const input = event.input as { path?: string } | undefined;
		const verdict = askGate(payloadFor("PreToolUse", "Write", ctx.sessionManager.getSessionId(), { path: input?.path ?? "" }));
		if (verdict.allowed) {
			return undefined;
		}
		if (ctx.hasUI) {
			ctx.ui.notify(verdict.reason, "warning");
		}
		return { block: true, reason: verdict.reason };
	});
}

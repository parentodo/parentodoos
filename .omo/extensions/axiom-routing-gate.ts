/**
 * Axiom routing gate (repo-local).
 *
 * Forces the "load the applicable axiom skill" check before the first Swift edit
 * of a session in this repo: a write/edit of a .swift file under parentodo-ios/
 * is blocked until the session has read one .agents/skills/axiom-<name>/SKILL.md.
 *
 * - session_start: arm the gate when the cwd vendors the axiom skills.
 * - before_agent_start: state the rule in the system prompt, so the check is
 *   visible from the first turn instead of arriving as a surprise block.
 * - tool_call (write/edit): refuse the gated edit, naming the candidate skills.
 * - tool_result (read): record an axiom SKILL.md read as the session's evidence.
 *
 * Escape hatch: PARENTODO_AXIOM_GATE=off disables the block for one session.
 */

import * as fs from "node:fs";
import * as path from "node:path";
import * as os from "node:os";
import type { ExtensionAPI } from "@code-yeongyu/senpi";

const STATE_ROOT = path.join(os.homedir(), ".omo", "agent", "state", "axiom-routing");
const MARKER_TTL_MS = 7 * 24 * 60 * 60 * 1000;
const GATED_EXTENSION = ".swift";
const GATED_DIR = "parentodo-ios";

const PROMPT_RULE = [
	"<axiom-routing-gate>",
	"Before the first write or edit of a .swift file under parentodo-ios/ in this session, read at least one applicable SKILL.md under .agents/skills/axiom-<name>/ and say which one you took and why.",
	"The write tool refuses that first edit until such a read is recorded, and the refusal names the candidate skills. Do not read the refusal as a permission problem.",
	"</axiom-routing-gate>",
].join("\n");

function markerPath(sessionId: string): string {
	const safe = sessionId.replace(/[^A-Za-z0-9._-]/g, "_");
	return path.join(STATE_ROOT, `${safe}.json`);
}

function readEvidence(sessionId: string): string[] {
	try {
		const parsed = JSON.parse(fs.readFileSync(markerPath(sessionId), "utf8")) as { read?: string[] };
		return Array.isArray(parsed.read) ? parsed.read : [];
	} catch {
		return [];
	}
}

function writeEvidence(sessionId: string, evidence: string[]): void {
	try {
		fs.mkdirSync(STATE_ROOT, { recursive: true });
		fs.writeFileSync(markerPath(sessionId), JSON.stringify({ read: evidence }, null, 2));
	} catch {
		// A marker that cannot be written only makes the gate stricter, never looser.
	}
}

function pruneMarkers(): void {
	try {
		const now = Date.now();
		for (const entry of fs.readdirSync(STATE_ROOT)) {
			const full = path.join(STATE_ROOT, entry);
			try {
				if (now - fs.statSync(full).mtimeMs > MARKER_TTL_MS) {
					fs.unlinkSync(full);
				}
			} catch {
				// Another session pruned the same marker first.
			}
		}
	} catch {
		// No state directory yet.
	}
}

function isAxiomSkillPath(filePath: string): boolean {
	return /(^|\/)\.agents\/skills\/axiom-[^/]+\/SKILL\.md$/.test(filePath.replace(/\\/g, "/"));
}

function isGatedWrite(resolved: string): boolean {
	const normalized = resolved.replace(/\\/g, "/");
	return normalized.endsWith(GATED_EXTENSION) && normalized.includes(`/${GATED_DIR}/`);
}

function candidateSkills(cwd: string): string[] {
	const root = path.join(cwd, ".agents", "skills");
	try {
		return fs
			.readdirSync(root, { withFileTypes: true })
			.filter((entry) => entry.isDirectory() && entry.name.startsWith("axiom-"))
			.map((entry) => `.agents/skills/${entry.name}/SKILL.md`)
			.slice(0, 40);
	} catch {
		return [];
	}
}

export default function axiomRoutingGate(pi: ExtensionAPI) {
	let armed = false;
	let cwd = process.cwd();
	let lastRefusal: string | undefined;

	pi.on("session_start", async (_event, ctx) => {
		cwd = ctx.cwd ?? process.cwd();
		armed = fs.existsSync(path.join(cwd, GATED_DIR)) && fs.existsSync(path.join(cwd, ".agents", "skills"));
		if (armed) {
			pruneMarkers();
		}
	});

	pi.on("before_agent_start", async (event) => {
		if (!armed) {
			return undefined;
		}
		const rule = lastRefusal ? `${PROMPT_RULE}\n<axiom-routing-gate-refused>${lastRefusal}</axiom-routing-gate-refused>` : PROMPT_RULE;
		return { systemPrompt: `${event.systemPrompt}\n\n${rule}` };
	});

	pi.on("tool_result", async (event, ctx) => {
		if (!armed || event.toolName !== "read") {
			return undefined;
		}
		const input = event.input as { path?: string } | undefined;
		const filePath = input?.path ?? "";
		if (!filePath || event.isError === true || !isAxiomSkillPath(filePath)) {
			return undefined;
		}
		const sessionId = ctx.sessionManager.getSessionId();
		const resolved = path.isAbsolute(filePath) ? filePath : path.resolve(cwd, filePath);
		const evidence = readEvidence(sessionId);
		if (!evidence.includes(resolved)) {
			writeEvidence(sessionId, [...evidence, resolved]);
		}
		return undefined;
	});

	pi.on("tool_call", async (event, ctx) => {
		if (!armed || (event.toolName !== "write" && event.toolName !== "edit")) {
			return undefined;
		}
		if (process.env.PARENTODO_AXIOM_GATE === "off") {
			return undefined;
		}
		const input = event.input as { path?: string } | undefined;
		if (!input?.path) {
			return undefined;
		}
		const resolved = path.isAbsolute(input.path) ? input.path : path.resolve(cwd, input.path);
		if (!isGatedWrite(resolved)) {
			return undefined;
		}

		if (readEvidence(ctx.sessionManager.getSessionId()).length > 0) {
			return undefined;
		}

		const skills = candidateSkills(cwd);
		const refusal = [
			`AXIOM ROUTING GATE: refusing this edit to ${path.relative(cwd, resolved)}.`,
			"This session has not read any applicable axiom skill yet, and this repo requires that check before Swift work.",
			skills.length > 0
				? `Read one of these first (then retry the edit unchanged): ${skills.join(", ")}`
				: "Read the applicable SKILL.md under .agents/skills/axiom-*/ first, then retry the edit unchanged.",
			"If no axiom skill applies, say in one line which ones you considered and why none fits, then set PARENTODO_AXIOM_GATE=off for this session only.",
		].join(" ");
		lastRefusal = refusal;
		if (ctx.hasUI) {
			ctx.ui.notify(refusal, "warning");
		}
		return { block: true, reason: refusal };
	});
}

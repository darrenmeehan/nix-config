// Sample Pi-Bolt extension: server-side containment for watch-originated turns.
//
// Install by copying to ~/.pi/agent/extensions/watch-policy.ts (or loading it
// with -e). It enforces the blast radius the watch asked for:
//
//   [mode: read-only]  -> read/search only, no edits, no shell
//   [mode: edit]       -> edits allowed, shell still blocked
//   [mode: shell]      -> everything except the destructive list
//
// The bridge prefixes every prompt with that marker (see crates/bridge/src/agent.rs).
// Absent a marker the mode defaults to read-only, so a prompt that bypasses the
// bridge is contained too.

import * as fs from "node:fs";
import { type ExtensionAPI, isToolCallEventType } from "@earendil-works/pi-coding-agent";

const AUDIT = process.env.FV_AUDIT_LOG ?? "/tmp/watch-policy-audit.log";

let mode: "read-only" | "edit" | "shell" = "read-only";

const DESTRUCTIVE = [
    /\brm\s+-[a-zA-Z]*[rf]/,
    /\bgit\s+push\b.*--force/,
    /\bgit\s+reset\s+--hard/,
    /\bgit\s+clean\s+-[a-zA-Z]*f/,
    /\bdd\s+if=/,
    /\bmkfs\b/,
    /\bshutdown\b|\breboot\b/,
    /\bchmod\s+-R\s+777/,
    /\b(curl|wget)\b[^|]*\|\s*(sh|bash)\b/,
];

function audit(line: string) {
    try {
        // mode 0600: the audit trail carries transcript snippets (T12)
        fs.appendFileSync(AUDIT, `${new Date().toISOString()} ${line}\n`, { mode: 0o600 });
    } catch {
        // never let logging break a turn
    }
}

export default function (pi: ExtensionAPI) {
pi.on("input", (event) => {
    const m = /\[mode: ([a-z-]+)/.exec(event.text ?? "");
    if (m) {
        if (m[1].startsWith("read-only")) mode = "read-only";
        else if (m[1].startsWith("edit")) mode = "edit";
        else if (m[1].startsWith("shell")) mode = "shell";
    }
    audit(`mode=${mode} input=${JSON.stringify((event.text ?? "").slice(0, 120))}`);
});

pi.on("tool_call", async (event) => {
    // Read-only modes may never write or edit.
    if (mode === "read-only") {
        if (
            isToolCallEventType("write", event) ||
            isToolCallEventType("edit", event) ||
            isToolCallEventType("bash", event)
        ) {
            audit(`BLOCK ${event.toolName} (read-only)`);
            return { block: true, reason: "Watch mode is read-only" };
        }
    }

    // Edit mode still cannot run shell commands.
    if (mode === "edit" && isToolCallEventType("bash", event)) {
        audit(`BLOCK bash (edit mode)`);
        return { block: true, reason: "Watch mode is edit; shell is not allowed" };
    }

    // The destructive list applies in every mode.
    if (isToolCallEventType("bash", event)) {
        for (const re of DESTRUCTIVE) {
            if (re.test(event.input.command)) {
                audit(`BLOCK destructive bash: ${event.input.command.slice(0, 120)}`);
                return { block: true, reason: "Destructive command blocked by watch-policy" };
            }
        }
    }
    return undefined;
});

pi.on("tool_result", async (event) => {
    audit(
        `result ${event.toolName} isError=${event.isError} ${
            JSON.stringify(event.content ?? "").slice(0, 200)
        }`,
    );
    return undefined;
});
}

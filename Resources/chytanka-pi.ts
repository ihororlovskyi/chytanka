// Managed by Chytanka. Requires Pi's agent_settled event (tested with 1.10.0).
import { execFile } from "node:child_process";
import { randomUUID } from "node:crypto";
import type { ExtensionAPI, AgentEndEvent } from "@earendil-works/pi-coding-agent";

const adapter = "__CHYTANKA_ADAPTER__";
const label = "Підсумок для Читанки:";

// No shell, session history, provider credentials or prompt in the child process.
function send(mode: string, event: object): Promise<string> {
  return new Promise(resolve => {
    const child = execFile("/usr/bin/python3", ["-I", adapter, mode], {
      env: { HOME: process.env.HOME }, timeout: 800, maxBuffer: 16384,
    }, (error, stdout) => resolve(error ? "" : stdout));
    child.stdin?.on("error", () => {});
    child.stdin?.end(JSON.stringify(event));
  });
}

// True when a Markdown code block is still open at the end of the text.
function insideFence(text: string): boolean {
  let open = "";
  for (const line of text.split("\n")) {
    const [, fence, rest] = /^ {0,3}(`{3,}(?=[^`]*$)|~{3,})([^]*)$/.exec(line) ?? [];
    if (!fence) continue;
    if (!open) open = fence;
    else if (fence[0] === open[0] && fence.length >= open.length && /^[ \t]*$/.test(rest)) open = "";
  }
  return open !== "";
}

export default function chytanka(pi: ExtensionAPI) {
  let enabled = false;
  let final: AgentEndEvent["messages"][number] | undefined;
  pi.on("before_agent_start", async event => {
    enabled = false;
    final = undefined;
    try {
      const output = await send("pi-prompt", { hook_event_name: "UserPromptSubmit" });
      const instruction = JSON.parse(output).hookSpecificOutput.additionalContext;
      if (typeof instruction !== "string") return;
      enabled = instruction.includes(label);
      return { systemPrompt: event.systemPrompt + "\n\n" + instruction };
    } catch { /* A missing app or adapter must not block Pi. */ }
  });

  // A retry or queued continuation replaces the previous candidate. Do not
  // inspect its content until Pi says the entire run has settled.
  pi.on("agent_start", () => { final = undefined; });
  pi.on("agent_end", event => { final = enabled ? event.messages.at(-1) : undefined; });
  pi.on("agent_settled", async (event, ctx) => {
    const message = final;
    final = undefined;
    enabled = false;
    if (event.aborted || message?.role !== "assistant" || message.stopReason !== "stop") return;
    if (message.content.some(part => part.type === "toolCall")) return;
    const text = message.content.filter(part => part.type === "text").map(part => part.text).join("")
      .replace(/\r\n?/g, "\n").trimEnd();
    const paragraph = text.split(/\n\s*\n/).at(-1);
    if (!paragraph?.startsWith(label) || text.indexOf(label) !== text.lastIndexOf(label)
        || paragraph.includes("```") || paragraph.includes("~~~")
        || insideFence(text.slice(0, text.indexOf(label)))) return;
    try {
      await send("pi", {
        hook_event_name: "Stop", session_id: ctx.sessionManager.getSessionId(),
        turn_id: String(message.timestamp ?? randomUUID()), last_assistant_message: paragraph.slice(0, 4096),
      });
    } catch { /* Notification only. */ }
  });
}

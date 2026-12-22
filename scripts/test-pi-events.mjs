// Node 24. Exercise Pi's event handlers without a model, Pi profile or live socket.
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { stripTypeScriptTypes } from "node:module";

const source = readFileSync(new URL("../Resources/chytanka-pi.ts", import.meta.url), "utf8");
const sent = [];
let enabled = false;
let malformed;
const label = "Підсумок для Читанки:";
globalThis.fakeExec = (_, args, options, callback) => ({
  stdin: {
    on() {},
    end(data) {
      if (args.at(-1) === "pi-prompt") {
        callback(null, malformed ?? JSON.stringify({ hookSpecificOutput: { additionalContext: enabled ? label : 'Disabled' } }));
      } else {
        sent.push(JSON.parse(data));
        callback(null, "");
      }
    },
  },
});
const testSource = stripTypeScriptTypes(source).replace('import { execFile } from "node:child_process";',
  "const execFile = globalThis.fakeExec;");
const extension = await import("data:text/javascript;base64," + Buffer.from(testSource).toString("base64"));
const handlers = {};
extension.default({ on: (name, callback) => { handlers[name] = callback; } });
const ctx = { sessionManager: { getSessionId: () => "synthetic" } };
const answer = text => ({ role: "assistant", stopReason: "stop", timestamp: 42, content: [{ type: "text", text }] });
const marked = answer(label + " Проміжне.");
async function run(messages, aborted = false) {
  await handlers.before_agent_start({ systemPrompt: "test" });
  for (const message of messages) {
    handlers.agent_start();
    handlers.agent_end({ messages: [message] });
  }
  await handlers.agent_settled({ aborted }, ctx);
  await handlers.agent_settled({ aborted }, ctx);
}
await run([marked]);
enabled = true;
for (malformed of ["", "{", "{}"]) await run([marked]);
malformed = undefined;
await run([marked], true);
await run([marked, answer("No summary")]);
await run([{ ...marked, role: "toolResult" }]);
await run([{ ...marked, stopReason: "error" }]);
await run([{ ...marked, content: [...marked.content, { type: "toolCall" }] }]);
await run([answer(label + " Duplicate\n\n" + label + " Duplicate")]);
await run([answer("```\n\n" + label + " Quoted")]);
await run([answer("~~~\n\n" + label + " Quoted\n~~~")]);
await run([answer("~~~md\ntext\n\n" + label + " Quoted")]);
await run([answer("````\n```\n```\n\n" + label + " Quoted")]);
await run([answer("~~~\r\ncode\r\n\r\n" + label + " Quoted")]);
await run([answer("```\r\ncode\r\n\r\n" + label + " Quoted")]);
await run([answer("    " + label + " Indented code")]);
await run([answer("~~~a\u2028b\n\n" + label + " Quoted")]);
await run([answer("```a\u2029b\n\n" + label + " Quoted")]);
await run([answer("~~~\ncode\n~~~\u00a0\n\n" + label + " Quoted")]);
assert.equal(sent.length, 0);
await run([answer("```code``` inline\n\n" + label + " Після коду.")]);
await run([answer("```\ncode\n``````\n\n" + label + " Після коду.")]);
await run([answer("~~~\r\ncode\r\n~~~\r\n\r\n" + label + " Після коду.")]);
assert.equal(sent.splice(0).length, 3);
await run([marked, answer("Ordinary answer\n\n" + label + " Готово.")]);
assert.deepEqual(sent, [{ hook_event_name: "Stop", session_id: "synthetic", turn_id: "42",
  last_assistant_message: label + " Готово." }]);
console.log("Pi event tests passed");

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
// An agent may run this test.
delete process.env.CLAUDECODE;
delete process.env.CODEX_THREAD_ID;
const answer = text => ({ role: "assistant", stopReason: "stop", timestamp: 42, content: [{ type: "text", text }] });
const marked = answer(label + " Проміжне.");
async function run(messages, aborted = false, mode = "tui") {
  await handlers.before_agent_start({ systemPrompt: "test" }, { ...ctx, mode });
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
// A session that a program or another agent started is not read.
for (const mode of ["print", "json", "rpc"]) await run([marked], false, mode);
for (const name of ["CLAUDECODE", "CODEX_THREAD_ID"]) {
  process.env[name] = "1";
  await run([marked]);
  delete process.env[name];
}
await run([marked, answer("No summary")]);
await run([{ ...marked, role: "toolResult" }]);
await run([{ ...marked, stopReason: "error" }]);
await run([{ ...marked, content: [...marked.content, { type: "toolCall" }] }]);
assert.equal(sent.length, 0);
// A marked summary that cannot be read is reported by the mark alone, without its text.
const unread = count => assert.deepEqual(sent.splice(0).map(event => event.last_assistant_message), Array(count).fill("♆"));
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
unread(11);
await run([answer("```code``` inline\n\n" + label + " Після коду.")]);
await run([answer("```\ncode\n``````\n\n" + label + " Після коду.")]);
await run([answer("~~~\r\ncode\r\n~~~\r\n\r\n" + label + " Після коду.")]);
assert.equal(sent.splice(0).length, 3);
await run([answer(label + "\n\nOne\n\nTwo")]);
unread(1);
await run([answer("Ordinary answer\n\n" + label + "\n\nНижче.")]);
assert.equal(sent.pop()?.last_assistant_message, label + " Нижче.");
for (const reply of ["Answer\n\n---\n\n" + label + "\nНижче.", "Answer\n---\n" + label + "\nНижче.\n\n---"]) {
  await run([answer(reply)]);
  assert.equal(sent.pop()?.last_assistant_message, label + "\nНижче.");
}
// The mark counts only at the start of a line and may stand beside the old label in the answer.
for (const [reply, paragraph] of [
  ["Answer about ♆ and " + label + "\n\n---\n\n♆ Читанка. Готово.", "♆ Читанка. Готово."],
  ["Answer\n\n♆\n\nНижче.", "♆ Нижче."],
]) {
  await run([answer(reply)]);
  assert.equal(sent.pop()?.last_assistant_message, paragraph);
}
for (const reply of ["♆ One\n\n♆ Two", "```\n\n♆ Quoted", "♆ One\n\nOrdinary answer"]) {
  await run([answer(reply)]);
  unread(1);
}
await run([answer("Answer\n\n    ♆ Code")]);
assert.equal(sent.length, 0);
await run([marked, answer("Ordinary answer\n\n" + label + " Готово.")]);
assert.deepEqual(sent, [{ hook_event_name: "Stop", session_id: "synthetic", turn_id: "42",
  last_assistant_message: label + " Готово." }]);
sent.length = 0;
await handlers.session_shutdown({ reason: "reload" }, ctx);
assert.equal(sent.length, 0);
await handlers.session_shutdown({ reason: "quit" }, ctx);
assert.deepEqual(sent, [{ hook_event_name: "SessionEnd", session_id: "synthetic" }]);
console.log("Pi event tests passed");

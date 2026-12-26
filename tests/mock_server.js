// Mock of the MiniMax OpenAI-compatible API for the Maxwell self-test.
// Plays a scripted three-step agent turn and checks that each request the
// plugin sends is well formed. Usage: node tests/mock_server.js [port]
const http = require("http");

const port = Number(process.argv[2] || 8765);
let step = 0;
let failNext = 0;
const stats = { images: 0, editorState: false, retried: 0, subModel: "", subCouldDelegate: false, mainCouldDelegate: false };

// A turn that delegates: the main agent calls run_subagent, the sub-agent
// writes a file and reports, and the main agent finishes.
function delegationScript(body, system) {
  const messages = body.messages;
  const last = messages[messages.length - 1];
  const canDelegate = body.tools.some((t) => t.function.name === "run_subagent");
  if (system.includes("You are a sub-agent")) {
    stats.subModel = body.model;
    stats.subCouldDelegate = canDelegate;
    if (last.role === "user") {
      return { reasoning: "Doing the delegated work.", calls: [
        call(0, "call_s1", "get_project_info", {}),
        call(1, "call_s2", "write_file", { path: "res://_selftest/sub.gd", content: "extends Node\n" }),
      ] };
    }
    return { content: "SUB REPORT: created res://_selftest/sub.gd." };
  }
  const lastUser = [...messages].reverse().find((m) => m.role === "user");
  const text = lastUser ? (typeof lastUser.content === "string" ? lastUser.content : JSON.stringify(lastUser.content)) : "";
  if (!text.includes("DELEGATE")) return null;
  stats.mainCouldDelegate = canDelegate;
  if (last.role === "tool") return { content: "Main done." };
  return { reasoning: "This is a job for a sub-agent.", calls: [call(0, "call_d1", "run_subagent", { task: "Create res://_selftest/sub.gd with an empty Node script and report." })] };
}

const PLAYER_SCRIPT = 'extends Sprite2D\n\n@export var speed: float = 200.0\n\n\nfunc _process(delta: float) -> void:\n\tposition.x += speed * delta\n';

function call(index, id, name, args) {
  return { index, id, type: "function", function: { name, arguments: JSON.stringify(args) } };
}

// Each step: reasoning text, answer text and tool calls to stream back.
const STEPS = [
  {
    reasoning: "The user wants a player. I will create the scene and the script.",
    calls: [
      call(0, "call_a1", "get_project_info", {}),
      call(1, "call_a2", "create_scene", { path: "res://_selftest/level.tscn", root_type: "Node2D", root_name: "Level" }),
      call(2, "call_a3", "write_file", { path: "res://_selftest/player.gd", content: PLAYER_SCRIPT }),
    ],
  },
  {
    reasoning: "Now the node.",
    content: "Adding the player node.",
    calls: [
      call(0, "call_b1", "add_node", { parent_path: ".", type: "Sprite2D", name: "Player" }),
      call(1, "call_b2", "set_node_property", { node_path: "Player", property: "position", value: "Vector2(100, 50)" }),
      call(2, "call_b3", "attach_script", { node_path: "Player", script_path: "res://_selftest/player.gd" }),
      call(3, "call_b4", "edit_file", { path: "res://_selftest/player.gd", old_text: "200.0", new_text: "320.0" }),
      call(4, "call_b5", "get_scene_tree", {}),
      call(5, "call_b6", "get_class_info", { class_name: "Sprite2D", filter: "frame" }),
      call(6, "call_b7", "read_file", { path: "res://_selftest/player.gd" }),
      call(7, "call_b8", "search_files", { query: "speed", path: "res://_selftest" }),
      call(8, "call_b9", "set_node_property", { node_path: "Player", property: "position", value: "OS.get_name()" }),
      call(9, "call_b10", "write_file", { path: "res://addons/maxwell/plugin.gd", content: "broken" }),
      call(10, "call_b11", "save_scene", {}),
    ],
  },
  {
    reasoning: "More scene work.",
    calls: [
      call(0, "call_c1", "write_file", { path: "res://_selftest/bad.gd", content: 'extends Node2D\n\nfunc _ready() -> void:\n\tvar x: int = "hello"\n\tprint(undefined_thing)\n' }),
      call(1, "call_c2", "add_node", { parent_path: ".", type: "Area2D", name: "Zone" }),
      call(2, "call_c3", "add_node", { parent_path: "Zone", type: "CollisionShape2D", name: "Shape" }),
      call(3, "call_c4", "set_node_resource", { node_path: "Zone/Shape", property: "shape", resource_type: "RectangleShape2D", properties: { size: "Vector2(32, 64)" } }),
      call(4, "call_c5", "connect_signal", { source_path: "Zone", signal: "body_entered", target_path: "Player", method: "_on_zone_body_entered" }),
      call(5, "call_c6", "rename_node", { node_path: "Zone", new_name: "Trigger" }),
      call(6, "call_c7", "add_node", { parent_path: ".", type: "Node2D", name: "Group" }),
      call(7, "call_c8", "move_node", { node_path: "Trigger", new_parent_path: "Group" }),
      call(8, "call_c9", "add_input_action", { action: "selftest_jump", keys: ["Space"], mouse_buttons: ["left"] }),
      call(9, "call_c10", "write_file", { path: "res://_selftest/coin.tscn", content: '[gd_scene format=3]\n\n[node name="Coin" type="Node2D"]\n' }),
      call(10, "call_c11", "instantiate_scene", { parent_path: ".", scene_path: "res://_selftest/coin.tscn", name: "Coin1" }),
      call(11, "call_c12", "save_scene", {}),
      call(12, "call_c13", "get_game_output", { wait_seconds: 0 }),
      call(13, "call_c14", "web_search", { query: "Godot 4 CharacterBody2D" }),
      call(14, "call_c15", "capture_view", { view: "editor" }),
    ],
  },
  { content: "Listo: creé **Player** con `speed` — ¡a jugar! ñ€😀\n\n```gdscript\nvar a := [1, 2]\n```\n" },
];

function validate(body) {
  const problems = [];
  if (!body.model) problems.push("missing model");
  if (body.stream !== true) problems.push("stream is not true");
  if (!Array.isArray(body.tools) || body.tools.length === 0) problems.push("missing tools");
  const messages = body.messages || [];
  if (!messages.length || messages[0].role !== "system") problems.push("first message is not system");
  const pending = new Set();
  for (const m of messages) {
    if (m.role === "assistant") {
      if (pending.size) problems.push("assistant message before tool results: " + [...pending]);
      if (typeof m.content !== "string") problems.push("assistant content is not a string");
      for (const c of m.tool_calls || []) pending.add(c.id);
      if (m.tool_calls && !m.reasoning_content) problems.push("assistant tool message lost reasoning_content");
    } else if (m.role === "user") {
      if (pending.size) problems.push("user message before tool results: " + [...pending]);
      if (Array.isArray(m.content)) {
        for (const part of m.content) {
          if (part.type === "image_url") {
            if (!/^data:image\/jpeg;base64,\/9j\//.test(part.image_url.url)) problems.push("image is not a base64 JPEG");
            else stats.images += 1;
          }
        }
      } else if (typeof m.content !== "string") problems.push("user content is neither text nor parts");
      else if (m.content.includes("<editor_state>")) stats.editorState = true;
    } else if (m.role === "tool") {
      if (!pending.delete(m.tool_call_id)) problems.push("tool result without a call: " + m.tool_call_id);
      if (typeof m.content !== "string") problems.push("tool content is not a string");
    }
  }
  if (pending.size) problems.push("tool calls without results: " + [...pending]);
  return problems;
}

// Writes a string as SSE split at awkward byte offsets, so multi-byte
// characters and JSON lines get cut across TCP chunks.
function writeChopped(res, text, done) {
  const bytes = Buffer.from(text, "utf8");
  let offset = 0;
  const tick = () => {
    if (offset >= bytes.length) return done();
    const size = 1 + ((offset * 7) % 23);
    res.write(bytes.subarray(offset, offset + size));
    offset += size;
    setImmediate(tick);
  };
  tick();
}

function sse(events) {
  return events.map((e) => "data: " + (typeof e === "string" ? e : JSON.stringify(e)) + "\n\n").join("");
}

function buildStream(script) {
  const events = [];
  const chunk = (delta, finish) => ({ id: "x", object: "chat.completion.chunk", choices: [{ index: 0, delta, finish_reason: finish || null }] });
  events.push(chunk({ role: "assistant" }));
  for (const piece of (script.reasoning || "").match(/.{1,9}/gs) || []) events.push(chunk({ reasoning_content: piece }));
  for (const piece of (script.content || "").match(/.{1,5}/gsu) || []) events.push(chunk({ content: piece }));
  for (const c of script.calls || []) {
    events.push(chunk({ tool_calls: [{ index: c.index, id: c.id, type: "function", function: { name: c.function.name, arguments: "" } }] }));
    for (const piece of c.function.arguments.match(/.{1,11}/gs) || []) events.push(chunk({ tool_calls: [{ index: c.index, function: { arguments: piece } }] }));
  }
  events.push(chunk({}, script.calls ? "tool_calls" : "stop"));
  events.push({ id: "x", choices: [], usage: { prompt_tokens: 1234, completion_tokens: 56, total_tokens: 1290 } });
  events.push("[DONE]");
  return sse(events);
}

http
  .createServer((req, res) => {
    let raw = "";
    req.on("data", (d) => (raw += d));
    req.on("end", () => {
      if (req.url.endsWith("/token_plan/remains_percent")) {
        res.writeHead(200, { "Content-Type": "application/json" });
        return res.end(JSON.stringify({ model_remains: [{ model_name: "general", current_interval_used_percent: "8%", current_interval_status: 1, remains_time: 1553506, current_weekly_used_percent: "19%", current_weekly_status: 1 }], base_resp: { status_code: 0, status_msg: "success" } }));
      }
      if (req.url === "/reset") {
        step = 0;
        failNext = 0;
        stats.images = 0;
        stats.editorState = false;
        stats.retried = 0;
        return res.end("ok");
      }
      if (req.url === "/fail-next") {
        failNext = 1;
        return res.end("ok");
      }
      if (req.url === "/stats") {
        return res.end(JSON.stringify(stats));
      }
      if (req.url === "/v1/coding_plan/search") {
        if (req.headers.authorization !== "Bearer test-key") {
          res.writeHead(401);
          return res.end("{}");
        }
        res.writeHead(200, { "Content-Type": "application/json" });
        return res.end(JSON.stringify({ organic: [{ title: "Mock result for " + JSON.parse(raw).q, link: "https://example.com/doc", snippet: "move_and_slide() uses velocity.", date: "Jan 1, 2026" }], base_resp: { status_code: 0, status_msg: "success" } }));
      }
      if (req.url !== "/v1/chat/completions" || req.method !== "POST") {
        res.writeHead(404);
        return res.end("not found");
      }
      if (req.headers.authorization !== "Bearer test-key") {
        res.writeHead(401, { "Content-Type": "application/json" });
        return res.end(JSON.stringify({ error: { message: "invalid api key", type: "authentication_error" } }));
      }
      if (failNext > 0) {
        failNext -= 1;
        stats.retried += 1;
        res.writeHead(503, { "Content-Type": "application/json" });
        return res.end(JSON.stringify({ error: { message: "overloaded" } }));
      }
      let body;
      try {
        body = JSON.parse(raw);
      } catch (e) {
        res.writeHead(400);
        return res.end(JSON.stringify({ error: { message: "body is not JSON" } }));
      }
      const system = (body.messages && body.messages[0] && body.messages[0].content) || "";
      if (system.startsWith("You are compacting")) {
        console.log("compaction request, transcript chars=" + body.messages[1].content.length);
        res.writeHead(200, { "Content-Type": "text/event-stream" });
        return writeChopped(res, buildStream({ reasoning: "Summarizing.", content: "SUMMARY: the user asked for a player; a Level scene with a Player sprite exists." }), () => res.end());
      }
      const problems = validate(body);
      if (problems.length) {
        console.log("INVALID REQUEST:", problems.join("; "));
        res.writeHead(400, { "Content-Type": "application/json" });
        return res.end(JSON.stringify({ error: { message: "mock validation failed: " + problems.join("; ") } }));
      }
      const delegated = delegationScript(body, system);
      const script = delegated || STEPS[Math.min(step, STEPS.length - 1)];
      console.log(`step ${step}: model=${body.model} effort=${body.reasoning_effort} messages=${body.messages.length}${delegated ? " (delegation)" : ""}`);
      if (!delegated) step += 1;
      res.writeHead(200, { "Content-Type": "text/event-stream", "Cache-Control": "no-cache" });
      writeChopped(res, buildStream(script), () => res.end());
    });
  })
  .listen(port, "127.0.0.1", () => console.log("mock listening on " + port));

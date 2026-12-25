import test from "node:test";
import assert from "node:assert/strict";
import http from "node:http";
import fs from "node:fs";
import plugin, { TOOL_SPECS, callBridge } from "../index.mjs";

const manifest = JSON.parse(
  fs.readFileSync(new URL("../openclaw.plugin.json", import.meta.url), "utf8"),
);

test("manifest declares every registered tool", () => {
  const registered = TOOL_SPECS.map((t) => t.name).sort();
  const declared = [...manifest.contracts.tools].sort();
  assert.deepEqual(registered, declared);
});

test("plugin registers all tools with valid schemas", () => {
  const seen = [];
  plugin.register({
    pluginConfig: {},
    registerTool(factory, opts) {
      assert.equal(typeof factory, "function");
      const tool = factory({ sessionKey: "agent:creator-manager:main", agentId: "creator-manager" });
      assert.equal(tool.name, opts.name);
      assert.equal(tool.parameters.type, "object");
      seen.push(tool.name);
    },
  });
  assert.equal(seen.length, TOOL_SPECS.length);
});

test("callBridge rejects missing token and non-loopback URLs", async () => {
  delete process.env.CREATOR_AGENT_BRIDGE_TOKEN;
  const noTok = await callBridge("ca_list_projects", {}, {});
  assert.equal(noTok.ok, false);
  assert.match(noTok.error, /token/i);

  process.env.CREATOR_AGENT_BRIDGE_TOKEN = "test-secret";
  const remote = await callBridge("ca_list_projects", {}, {}, { bridgeUrl: "https://example.com" });
  assert.equal(remote.ok, false);
  assert.match(remote.error, /loopback/i);
  delete process.env.CREATOR_AGENT_BRIDGE_TOKEN;
});

test("callBridge posts authenticated JSON to loopback server", async () => {
  let received;
  const server = http.createServer((req, res) => {
    let body = "";
    req.on("data", (c) => (body += c));
    req.on("end", () => {
      received = { auth: req.headers.authorization, path: req.url, body: JSON.parse(body) };
      res.writeHead(200, { "Content-Type": "application/json" });
      res.end(JSON.stringify({ ok: true, projects: [] }));
    });
  });
  await new Promise((r) => server.listen(0, "127.0.0.1", r));
  const { port } = server.address();
  try {
    process.env.CREATOR_AGENT_BRIDGE_TOKEN = "tok-123";
    const res = await callBridge(
      "ca_list_projects",
      { includeArchived: false },
      { sessionKey: "agent:creator-manager:main", agentId: "creator-manager" },
      { bridgeUrl: `http://127.0.0.1:${port}` },
    );
    assert.equal(res.ok, true);
    assert.equal(received.auth, "Bearer tok-123");
    assert.equal(received.path, "/v1/tool");
    assert.equal(received.body.tool, "ca_list_projects");
    assert.equal(received.body.caller.sessionKey, "agent:creator-manager:main");
  } finally {
    delete process.env.CREATOR_AGENT_BRIDGE_TOKEN;
    server.close();
  }
});

// Private stdio MCP server spawned by ACP backends to expose only SafaPi's audited tools.
import { createConnection } from 'node:net';
import { ALLOWED_SAFAPI_TOOL_NAMES, SAFARI_TOOL_BY_NAME, SAFARI_TOOL_DEFS } from './safari-tool-defs.mjs';

const args = process.argv.slice(2);
const socketIdx = args.indexOf('--socket');
const socketPath = socketIdx >= 0 ? args[socketIdx + 1] : '';
const token = process.env.SAFAPI_MCP_TOKEN || '';

if (!socketPath || !token) {
  process.stderr.write('safari-mcp-server requires --socket and SAFAPI_MCP_TOKEN\n');
  process.exit(1);
}

const send = obj => {
  process.stdout.write(JSON.stringify(obj) + '\n');
};

const callBridgeSocket = (name, toolArgs) =>
  new Promise((resolve, reject) => {
    const conn = createConnection(socketPath);
    let buf = '';
    let settled = false;
    const timeoutMs = (name === 'workspace_delete' || name === 'workspace_run_command') ? 185000 : 28000;
    const timer = setTimeout(() => {
      if (!settled) {
        settled = true;
        conn.destroy();
        reject(new Error('SafaPi bridge request timed out'));
      }
    }, timeoutMs);
    conn.on('connect', () => {
      conn.write(JSON.stringify({ token, name, arguments: toolArgs || {} }) + '\n');
    });
    conn.on('data', chunk => {
      buf += chunk.toString('utf8');
      const nl = buf.indexOf('\n');
      if (nl >= 0 && !settled) {
        settled = true;
        clearTimeout(timer);
        const line = buf.slice(0, nl).trim();
        conn.end();
        try {
          resolve(JSON.parse(line));
        } catch {
          reject(new Error('Invalid bridge response JSON'));
        }
      }
    });
    conn.on('error', err => {
      if (!settled) {
        settled = true;
        clearTimeout(timer);
        reject(err);
      }
    });
    conn.on('end', () => {
      if (!settled) {
        settled = true;
        clearTimeout(timer);
        reject(new Error('Bridge socket closed without reply'));
      }
    });
  });

const handleMessage = async msg => {
  const { id, method, params } = msg;
  if (!method) return;

  if (method === 'initialize') {
    if (id !== undefined) {
      send({
        jsonrpc: '2.0',
        id,
        result: {
          protocolVersion: typeof params?.protocolVersion === 'string' ? params.protocolVersion : '2024-11-05',
          capabilities: { tools: {} },
          serverInfo: { name: 'safapi', version: '1.0.0' },
        },
      });
    }
    return;
  }

  if (method === 'notifications/initialized' || method === 'notifications/cancelled') {
    return;
  }

  if (method === 'ping') {
    if (id !== undefined) send({ jsonrpc: '2.0', id, result: {} });
    return;
  }

  if (method === 'tools/list') {
    if (id !== undefined) {
      send({
        jsonrpc: '2.0',
        id,
        result: {
          tools: SAFARI_TOOL_DEFS.map(t => ({
            name: t.name,
            description: t.description,
            inputSchema: t.inputSchema,
          })),
        },
      });
    }
    return;
  }

  if (method === 'tools/call') {
    if (id === undefined) return;
    const name = typeof params?.name === 'string' ? params.name : '';
    if (!ALLOWED_SAFAPI_TOOL_NAMES.has(name)) {
      send({
        jsonrpc: '2.0',
        id,
        result: {
          content: [{ type: 'text', text: JSON.stringify({ error: `Tool not permitted: ${name}` }) }],
          isError: true,
        },
      });
      return;
    }
    try {
      const def = SAFARI_TOOL_BY_NAME.get(name);
      const rawArgs = params?.arguments && typeof params.arguments === 'object' && !Array.isArray(params.arguments)
        ? { ...params.arguments }
        : {};
      if (!def?.inputSchema?.properties?.toolSummary) {
        delete rawArgs.toolSummary;
      }
      const resp = await callBridgeSocket(name, rawArgs);
      if (resp?.ok) {
        send({
          jsonrpc: '2.0',
          id,
          result: {
            content: [{ type: 'text', text: JSON.stringify(resp.data) }],
            isError: false,
          },
        });
      } else {
        send({
          jsonrpc: '2.0',
          id,
          result: {
            content: [{ type: 'text', text: JSON.stringify({ error: resp?.error || `SafaPi ${name} failed` }) }],
            isError: true,
          },
        });
      }
    } catch (err) {
      send({
        jsonrpc: '2.0',
        id,
        result: {
          content: [{ type: 'text', text: JSON.stringify({ error: String(err?.message || err) }) }],
          isError: true,
        },
      });
    }
    return;
  }

  if (id !== undefined) {
    send({
      jsonrpc: '2.0',
      id,
      error: { code: -32601, message: `Method not found: ${method}` },
    });
  }
};

let buffer = '';
process.stdin.on('data', chunk => {
  buffer += chunk.toString('utf8');
  const lines = buffer.split('\n');
  buffer = lines.pop() ?? '';
  for (const raw of lines) {
    const line = raw.trim();
    if (!line) continue;
    try {
      const msg = JSON.parse(line);
      void handleMessage(msg);
    } catch {
      // Ignore malformed lines
    }
  }
});
process.stdin.on('end', () => process.exit(0));

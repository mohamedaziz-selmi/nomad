// Live notes over WebSocket (/live?token=…). When rows change, the people
// they concern get {"type":"changed"} and their phone syncs at once. No row
// content travels here: what each person may read stays decided by /sync.
import { WebSocketServer } from 'ws';

const HEARTBEAT_MS = 30_000;

export class Live {
  constructor() {
    this.wss = new WebSocketServer({ noServer: true });
    this.sockets = new Map(); // userId -> Set<WebSocket>
    this.timer = setInterval(() => this.#heartbeat(), HEARTBEAT_MS);
    this.timer.unref?.();
  }

  /** Accepts upgrades on /live once `accounts` can check tokens. */
  attach(server, getAccounts) {
    server.on('upgrade', async (request, socket, head) => {
      const url = new URL(request.url, 'http://localhost');
      if (url.pathname !== '/live') return socket.destroy();
      const accounts = getAccounts();
      if (!accounts) {
        socket.write('HTTP/1.1 503 Service Unavailable\r\n\r\n');
        return socket.destroy();
      }
      let user;
      try {
        user = await accounts.caller(`Bearer ${url.searchParams.get('token') ?? ''}`);
      } catch {
        socket.write('HTTP/1.1 401 Unauthorized\r\n\r\n');
        return socket.destroy();
      }
      this.wss.handleUpgrade(request, socket, head, (ws) => this.#add(user._id, ws));
    });
  }

  #add(userId, ws) {
    ws.isAlive = true;
    ws.on('pong', () => {
      ws.isAlive = true;
    });
    ws.on('message', () => {}); // phones only listen
    ws.on('close', () => this.#remove(userId, ws));
    ws.on('error', () => this.#remove(userId, ws));
    if (!this.sockets.has(userId)) this.sockets.set(userId, new Set());
    this.sockets.get(userId).add(ws);
    ws.send(JSON.stringify({ type: 'hello' }));
  }

  #remove(userId, ws) {
    const set = this.sockets.get(userId);
    set?.delete(ws);
    if (set && set.size === 0) this.sockets.delete(userId);
  }

  #heartbeat() {
    for (const [userId, set] of this.sockets) {
      for (const ws of set) {
        if (!ws.isAlive) {
          ws.terminate();
          this.#remove(userId, ws);
          continue;
        }
        ws.isAlive = false;
        ws.ping();
      }
    }
  }

  isConnected(userId) {
    return (this.sockets.get(userId)?.size ?? 0) > 0;
  }

  get connected() {
    return [...this.sockets.values()].reduce((n, s) => n + s.size, 0);
  }

  /** Tells these people (all connected phones when `everyone`) to sync. */
  notify(userIds, { everyone = false } = {}) {
    const note = JSON.stringify({ type: 'changed' });
    const targets = everyone ? [...this.sockets.keys()] : [...new Set(userIds)];
    for (const userId of targets) {
      for (const ws of this.sockets.get(userId) ?? []) {
        if (ws.readyState === ws.OPEN) ws.send(note);
      }
    }
  }

  close() {
    clearInterval(this.timer);
    for (const set of this.sockets.values()) for (const ws of set) ws.terminate();
    this.wss.close();
  }
}

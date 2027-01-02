const MAX_BYTES = 128 * 1024;
const TTL_SECONDS = 7 * 24 * 60 * 60;
const ID_ALPHABET = "abcdefghjkmnpqrstuvwxyz023456789";
const ID_PATTERN = /^[a-z0-9]{6,16}$/;

const TEXT_HEADERS = {
	"content-type": "text/plain; charset=utf-8",
	"x-content-type-options": "nosniff",
	"x-robots-tag": "noindex, nofollow",
};

export interface LogKV {
	get(key: string): Promise<string | null>;
	put(
		key: string,
		value: ArrayBuffer | string,
		options?: { expirationTtl?: number },
	): Promise<void>;
}

export interface Env {
	LOGS: LogKV;
}

function makeId(length = 8): string {
	const bytes = new Uint8Array(length);
	crypto.getRandomValues(bytes);
	let id = "";
	for (const b of bytes) {
		id += ID_ALPHABET[b & 31];
	}
	return id;
}

export default {
	async fetch(request: Request, env: Env): Promise<Response> {
		const url = new URL(request.url);
		const path = url.pathname;

		if (request.method === "POST" && (path === "/log" || path === "/log/")) {
			const contentLength = Number(request.headers.get("content-length") ?? "0");
			if (contentLength > MAX_BYTES) {
				return new Response("log too large\n", {
					status: 413,
					headers: TEXT_HEADERS,
				});
			}
			const raw = await request.arrayBuffer();
			if (raw.byteLength === 0) {
				return new Response("empty log\n", {
					status: 400,
					headers: TEXT_HEADERS,
				});
			}
			if (raw.byteLength > MAX_BYTES) {
				return new Response("log too large\n", {
					status: 413,
					headers: TEXT_HEADERS,
				});
			}
			const id = makeId();
			await env.LOGS.put(id, raw, { expirationTtl: TTL_SECONDS });
			return new Response(url.origin + "/log/" + id + "\n", {
				status: 201,
				headers: TEXT_HEADERS,
			});
		}

		if (request.method === "GET" && path.startsWith("/log/")) {
			const id = path.slice("/log/".length);
			if (!ID_PATTERN.test(id)) {
				return new Response("not found\n", {
					status: 404,
					headers: TEXT_HEADERS,
				});
			}
			const body = await env.LOGS.get(id);
			if (body === null) {
				return new Response("not found\n", {
					status: 404,
					headers: TEXT_HEADERS,
				});
			}
			return new Response(body, {
				status: 200,
				headers: {
					...TEXT_HEADERS,
					"cache-control": "private, max-age=300",
				},
			});
		}

		return new Response("not found\n", { status: 404, headers: TEXT_HEADERS });
	},
};

import { expect, test } from "bun:test";

import worker, { type Env } from "./index.ts";

function fakeEnv(): Env {
	const store = new Map<string, string>();
	return {
		LOGS: {
			get(key) {
				return Promise.resolve(store.get(key) ?? null);
			},
			put(key, value) {
				store.set(
					key,
					typeof value === "string" ? value : new TextDecoder().decode(value),
				);
				return Promise.resolve();
			},
		},
	};
}

test("stores and serves a log", async () => {
	const env = fakeEnv();
	const post = await worker.fetch(
		new Request("https://leantube.app/log", {
			method: "POST",
			body: "2027-01-02 [INFO] hello from leantube\n",
		}),
		env,
	);
	expect(post.status).toBe(201);
	const link = (await post.text()).trim();
	expect(link).toMatch(/^https:\/\/leantube\.app\/log\/[a-z0-9]{8}$/);

	const get = await worker.fetch(new Request(link), env);
	expect(get.status).toBe(200);
	expect(get.headers.get("x-content-type-options")).toBe("nosniff");
	expect(await get.text()).toBe("2027-01-02 [INFO] hello from leantube\n");
});

test("rejects empty, oversized, and unknown logs", async () => {
	const env = fakeEnv();
	const empty = await worker.fetch(
		new Request("https://leantube.app/log", { method: "POST", body: "" }),
		env,
	);
	expect(empty.status).toBe(400);

	const huge = await worker.fetch(
		new Request("https://leantube.app/log", {
			method: "POST",
			body: "x".repeat(128 * 1024 + 1),
		}),
		env,
	);
	expect(huge.status).toBe(413);

	const missing = await worker.fetch(
		new Request("https://leantube.app/log/aaaaaaaa"),
		env,
	);
	expect(missing.status).toBe(404);
});

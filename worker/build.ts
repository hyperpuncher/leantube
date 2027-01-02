const outDir = "worker/.cloudflare/output/v1";
const bundleDir = outDir + "/workers/default/bundle";

const result = await Bun.build({
	entrypoints: ["worker/src/index.ts"],
	outdir: bundleDir,
	target: "browser",
	format: "esm",
	minify: true,
});
if (!result.success) {
	for (const log of result.logs) console.error(log);
	process.exit(1);
}

await Promise.all([
	Bun.write(
		outDir + "/config.json",
		JSON.stringify({
			producer: { name: "bun", version: Bun.version },
			buildContext: { isPreview: false, mode: "production" },
		}),
	),
	Bun.write(
		outDir + "/workers/default/worker.config.json",
		JSON.stringify({
			name: "leantube-logs",
			compatibilityDate: "2026-12-17",
			triggers: [
				{ type: "fetch", pattern: "leantube.app/log*", zone: "leantube.app" },
			],
			observability: { enabled: true, logs: { enabled: true } },
			workersDev: false,
			env: { LOGS: { type: "kv", id: "fcb62c4ac4114a7b83186102c732d760" } },
			manifest: { type: "partial", mainModule: "index.js", modules: {} },
		}),
	),
]);

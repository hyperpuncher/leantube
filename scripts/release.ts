// Read uploaded assets from `gh release view TAG --json assets`.
const {
	assets,
}: {
	assets: {
		name: string;
		digest: string | null;
		size: number;
	}[];
} = await Bun.stdin.json();
const { id, version, type, title, largeIcon } = await Bun.file("app/appinfo.json").json();
const repo = process.env.GITHUB_REPOSITORY ?? "hyperpuncher/leantube";
const sourceUrl = `https://github.com/${repo}`;
const rawBase = `https://raw.githubusercontent.com/${repo}/v${version}`;
const iconUri = `${rawBase}/app/${largeIcon}`;
const fullDescriptionUrl = `${rawBase}/packaging/webos/description.html`;
const output = `build/release/${version}`;
const filename = `${id}_${version}_arm.ipk`;
const asset = assets.find((asset) => asset.name === filename);
if (!asset?.digest?.startsWith("sha256:"))
	throw new Error(`missing GitHub SHA256: ${filename}`);
const shortDescription = "lightweight native ad-free YouTube client";
const manifest = {
	id,
	version,
	type,
	title,
	sourceUrl,
	rootRequired: false,
	// Draft asset URLs use a temporary tag. The feed needs the published URL.
	ipkUrl: `${sourceUrl}/releases/download/v${version}/${asset.name}`,
	ipkHash: { sha256: asset.digest.slice(7) },
	ipkSize: asset.size,
};
const packages = [
	{
		id,
		title,
		shortDescription,
		fullDescriptionUrl,
		category: "multimedia",
		iconUri,
		manifest,
	},
];
await Bun.write(`${output}/repo.json`, `${JSON.stringify({ packages }, null, "\t")}\n`);

console.log(`release files: ${output}`);

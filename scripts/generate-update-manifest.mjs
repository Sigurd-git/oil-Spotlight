import { writeFile, rename, stat } from 'node:fs/promises';
import { createHash } from 'node:crypto';
import { createReadStream } from 'node:fs';
import { execFileSync } from 'node:child_process';
import { basename } from 'node:path';
import { releases } from '../site/content/releases.ts';

const [plist, archive, output] = process.argv.slice(2);
if (!plist || !archive || !output) throw new Error('Usage: generate-update-manifest.mjs <Info.plist> <package> <output>');
const info = JSON.parse(execFileSync('python3', ['-c', `
import json, plistlib, sys
with open(sys.argv[1], 'rb') as source:
    info = plistlib.load(source)
keys = ('CFBundleShortVersionString', 'CFBundleVersion', 'LSMinimumSystemVersion', 'OilFindUpdateChannel')
print(json.dumps({key: info.get(key) for key in keys}))
`, plist], { encoding: 'utf8' }));
const version = info.CFBundleShortVersionString;
const build = Number(info.CFBundleVersion);
const minimumSystemVersion = info.LSMinimumSystemVersion;
const spotlight = info.OilFindUpdateChannel === 'spotlight-fork';
const archiveName = `oil-spotlight-${version}.dmg`;
if (info.OilFindUpdateChannel !== null && !spotlight) throw new Error('Unknown update channel.');
if (spotlight && (basename(archive) !== archiveName || !/^(0|[1-9]\d*)\.(0|[1-9]\d*)\.(0|[1-9]\d*)$/.test(version))) {
  throw new Error('The Spotlight release needs a three-component version and its matching archive name.');
}
if (!Number.isSafeInteger(build) || build <= 0 || !/^\d+(\.\d+){0,2}$/.test(minimumSystemVersion)) {
  throw new Error('Invalid build number or minimum system version.');
}
const release = releases.find(item => item.version === version);
if (!release || !release.notes.zh.length || !release.notes.en.length || [...release.notes.zh, ...release.notes.en].some(note => !note.trim())) {
  throw new Error(`Release notes for ${version} are missing in site/content/releases.ts. Packaging stopped.`);
}
const hash = createHash('sha256');
for await (const chunk of createReadStream(archive)) hash.update(chunk);
const manifest = {
  version, build,
  url: spotlight ? `https://github.com/Sigurd-git/oil-Spotlight/releases/download/spotlight-v${version}/${archiveName}`
    : `https://find.oiloil.org/downloads/Oil-Find-${version}.zip`,
  size: (await stat(archive)).size, sha256: hash.digest('hex'),
  minimumSystemVersion, published: release.date, notes: release.notes,
};
const temporary = `${output}.tmp`;
try {
  await writeFile(temporary, JSON.stringify(manifest, null, 2) + '\n');
  await rename(temporary, output);
} catch (error) {
  const { rm } = await import('node:fs/promises');
  await rm(temporary, { force: true });
  throw error;
}
console.log(`Manifest: ${output}`);

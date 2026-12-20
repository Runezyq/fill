#!/usr/bin/env bash
set -euo pipefail

SRC_DIR="$(cd "$(dirname "$0")" && pwd)"
DEST_DIR="${HOME}/.gemini/config/plugins/tokenfield-quota"

mkdir -p "${DEST_DIR}/scripts" "${DEST_DIR}/skills/tokenfield-quota" "${DEST_DIR}/assets" "${DEST_DIR}/sidecars/account-quota"
cp -f "${SRC_DIR}/plugin.json" "${DEST_DIR}/plugin.json"
cp -f "${SRC_DIR}/hooks.json" "${DEST_DIR}/hooks.json"
cp -f "${SRC_DIR}/README.md" "${DEST_DIR}/README.md"
cp -f "${SRC_DIR}/assets/logo.svg" "${DEST_DIR}/assets/logo.svg"
cp -f "${SRC_DIR}/scripts/sync-quota.mjs" "${DEST_DIR}/scripts/sync-quota.mjs"
cp -f "${SRC_DIR}/scripts/refresh-account-quota.mjs" "${DEST_DIR}/scripts/refresh-account-quota.mjs"
cp -f "${SRC_DIR}/sidecars/account-quota/sidecar.json" "${DEST_DIR}/sidecars/account-quota/sidecar.json"
cp -f "${SRC_DIR}/skills/tokenfield-quota/SKILL.md" "${DEST_DIR}/skills/tokenfield-quota/SKILL.md"
chmod +x "${DEST_DIR}/scripts/sync-quota.mjs"

node --input-type=module <<'JS'
import { existsSync, readFileSync, renameSync, statSync, unlinkSync, writeFileSync } from 'node:fs';
import { homedir } from 'node:os';
import { join } from 'node:path';
const file = join(homedir(), '.gemini', 'config', 'config.json');
const exists = existsSync(file);
const config = exists ? JSON.parse(readFileSync(file, 'utf8')) : {};
config.sidecars ??= {};
const key = 'tokenfield-quota/account-quota';
if (!Object.hasOwn(config.sidecars, key)) {
  config.sidecars[key] = { enabled: true };
  const temp = `${file}.tokenfield-${process.pid}.tmp`;
  try {
    writeFileSync(temp, `${JSON.stringify(config, null, 2)}\n`, { flag: 'wx', mode: exists ? statSync(file).mode & 0o777 : 0o600 });
    renameSync(temp, file);
  } catch (error) {
    try { unlinkSync(temp); } catch {}
    throw error;
  }
}
JS

PLUGIN_DATA="${HOME}/.gemini/antigravity/plugin_data/tokenfield-quota" \
  node "${DEST_DIR}/scripts/sync-quota.mjs" manual >/dev/null

echo "Installed tokenfield-quota plugin to ${DEST_DIR}"
echo "Bridge file updated: ${HOME}/.gemini/antigravity/plugin_data/tokenfield-quota/quota-bridge.json"

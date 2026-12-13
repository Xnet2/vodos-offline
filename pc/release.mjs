// מכין את pc/version.json לפני פרסום גרסה — ממנו התוכנה אצל המשתמשים יודעת שיש גרסה חדשה (ראו checkUpdate ב-sync.mjs).
// שימוש:  node pc/release.mjs "מה חדש 1" "מה חדש 2"
// אחר כך: commit + push, ופרסום release עם התגית v<גרסה> על אותו commit. ה-sha256 הוא של הקבצים כמו שהם נשמרים ב-git (LF).
import { createHash } from 'node:crypto';
import { readFileSync, writeFileSync } from 'node:fs';
import { dirname, join } from 'node:path';
import { fileURLToPath } from 'node:url';

const pc = dirname(fileURLToPath(import.meta.url));
const version = readFileSync(join(pc, '../app/AndroidManifest.xml'), 'utf8').match(/versionName="([\d.]+)"/)[1];
const own = readFileSync(join(pc, 'sync.mjs'), 'utf8').match(/const VERSION = '([\d.]+)'/)[1];
if (own !== version) throw new Error(`VERSION ב-sync.mjs הוא ${own}, והגרסה באפליקציה ${version}`);
const notes = process.argv.slice(2);
if (!notes.length) throw new Error('חסר מה חדש');
const files = {};
for (const n of ['sync.mjs', 'mtp.ps1', 'status.html'])
  files[n] = createHash('sha256').update(Buffer.from(readFileSync(join(pc, n), 'latin1').replace(/\r\n/g, '\n'), 'latin1')).digest('hex');
writeFileSync(join(pc, 'version.json'), JSON.stringify({ version, notes, files }, null, 2) + '\n');
console.log('version.json', version);

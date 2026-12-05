// 練習の振り返り(review_web/)が読む地図データ hazard.json を、アプリの同梱データから作る。
// Firebase Hosting へ置く前に firebase.json の predeploy から呼ばれる(手元で試すときも先に実行する)。
//   node tool/review_web/build_hazard.mjs
import { readFileSync, writeFileSync } from 'node:fs';
import { dirname, join } from 'node:path';
import { fileURLToPath } from 'node:url';

const root = join(dirname(fileURLToPath(import.meta.url)), '..', '..');
const src = JSON.parse(readFileSync(join(root, 'assets/data/sakuragawa_obstacles.json'), 'utf8'));
// ページが使うのは、場所の名前・桟橋と港の判定・危険区域の表示だけ。
const keys = ['channelCenterlines', 'navigableWaters', 'harborAreas', 'mooringAreas', 'turningAreas', 'dangerZoneBaselines', 'obstacles'];
const out = Object.fromEntries(keys.map(k => [k, src[k] ?? []]));
out.dataVersion = src.dataVersion ?? null;
writeFileSync(join(root, 'review_web/hazard.json'), JSON.stringify(out));
console.log('review_web/hazard.json', Math.round(JSON.stringify(out).length / 1024) + 'KB');

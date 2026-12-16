// flatnet-index.mjs — 把 DboTclUtils_GetDesignFlatNetNameInJSON 的输出做成「网络 -> 页」索引
//
//   node flatnet-index.mjs <flatnet.json> [out-index.json]
//
// 输入：GetDesignFlatNetNameInJSON 的原始输出（有 trailing comma 坏 JSON），本脚本会先修复再解析：
//   raw.replace(/,(\s*[}\]])/g, '$1')
// 结构：Design.Occ.<occurrenceName>.Pages.<pageName>.Wire[{ID, SchNetName, FlatNetName}]
//
// 输出 JSON：
//   { design, netCount, pageCount, wireCount,
//     nets: { "<flatNet>": { totalWires, pages: [{occ, page, wires, schNets:[...]}] } } }

import fs from 'node:fs';

const [, , inPath, outPath] = process.argv;
if (!inPath) {
  console.error('usage: node flatnet-index.mjs <flatnet.json> [out-index.json]');
  process.exit(2);
}

const raw = fs.readFileSync(inPath, 'utf8');
const trailing = (raw.match(/,(\s*[}\]])/g) || []).length;
const fixed = raw.replace(/,(\s*[}\]])/g, '$1');

let root;
try {
  root = JSON.parse(fixed);
} catch (e) {
  console.error(`JSON still invalid after trailing-comma repair: ${e.message}`);
  process.exit(1);
}

const occ = (root && root.Design && root.Design.Occ) || {};
const nets = new Map();
const pageSeen = new Set();
let wireCount = 0;

for (const [occName, occObj] of Object.entries(occ)) {
  const pages = (occObj && occObj.Pages) || {};
  for (const [pageName, pageObj] of Object.entries(pages)) {
    const key = `${occName}/${pageName}`;
    pageSeen.add(key);
    const wires = (pageObj && pageObj.Wire) || [];
    for (const w of wires) {
      if (!w || !w.FlatNetName) continue;
      wireCount++;
      const net = w.FlatNetName;
      if (!nets.has(net)) nets.set(net, { totalWires: 0, pages: new Map() });
      const rec = nets.get(net);
      rec.totalWires++;
      if (!rec.pages.has(key)) rec.pages.set(key, { occ: occName, page: pageName, wires: 0, schNets: new Set() });
      const p = rec.pages.get(key);
      p.wires++;
      if (w.SchNetName) p.schNets.add(w.SchNetName);
    }
  }
}

const out = {
  trailingCommasRepaired: trailing,
  netCount: nets.size,
  pageCount: pageSeen.size,
  wireCount,
  nets: {},
};
const sorted = [...nets.entries()].sort((a, b) => b[1].pages.size - a[1].pages.size || b[1].totalWires - a[1].totalWires);
for (const [name, rec] of sorted) {
  out.nets[name] = {
    totalWires: rec.totalWires,
    pages: [...rec.pages.values()].map(p => ({ occ: p.occ, page: p.page, wires: p.wires, schNets: [...p.schNets].sort() })),
  };
}

if (outPath) fs.writeFileSync(outPath, JSON.stringify(out, null, 2), 'utf8');

console.log(`trailing commas repaired: ${trailing}`);
console.log(`flat nets: ${out.netCount}  pages(occ/page): ${out.pageCount}  wires: ${wireCount}`);
console.log('top cross-page nets (by page count):');
for (const [name, rec] of sorted.slice(0, 12)) {
  const ps = [...rec.pages.values()].map(p => `${p.occ ? p.occ + '/' : ''}${p.page}`).join(', ');
  console.log(`  ${name}  pages=${rec.pages.size} wires=${rec.totalWires}  [${ps}]`);
}
if (outPath) console.log(`-> ${outPath}`);

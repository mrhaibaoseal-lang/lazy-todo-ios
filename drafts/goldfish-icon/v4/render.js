// 用法：node render.js（在 repo 外任一處執行也可）。把三個 SVG 轉成 1024 PNG，並截一張比較圖
const { chromium } = require('playwright'); const fs=require('fs'); const path=require('path');
(async()=>{const b=await chromium.launch();const p=await b.newPage({viewport:{width:1024,height:1024}});
for(const f of ['G1-clear','G2-amber-glass','G3-light-rays','G4-rim-glow']){const svg=fs.readFileSync(path.join(__dirname,f+'.svg'),'utf8');
await p.setContent(`<html><body style="margin:0">${svg}</body></html>`);await p.screenshot({path:path.join(__dirname,f+'.png'),clip:{x:0,y:0,width:1024,height:1024}});}
const c=await b.newPage({viewport:{width:1680,height:900},deviceScaleFactor:2});
await c.goto('file://'+path.join(__dirname,'compare.html'));await c.screenshot({path:path.join(__dirname,'比較.png'),fullPage:true});
await b.close();})();

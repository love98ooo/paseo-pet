// Execute only extracted pure layout functions in an isolated JS context. No app imports.
import fs from 'node:fs';
import path from 'node:path';
import vm from 'node:vm';
import { createHash } from 'node:crypto';
const [root, output] = process.argv.slice(2);
if (!root || !output) throw new Error('Usage: node extract-codex-layout-fixtures.mjs CODEX_SOURCE OUTPUT.json');
const bootstrapPath = 'extracted/app/.vite/build/early-bootstrap-916-5cf181a62de3d3c8.js';
const stackPath = 'extracted/app/webview/assets/async/976185.d6427dfaa7.js';
const source = fs.readFileSync(path.join(root, bootstrapPath), 'utf8');
const stackSource = fs.readFileSync(path.join(root, stackPath), 'utf8');
function sliceBetween(text, begin, end, includeEnd = 0) {
  const start = text.indexOf(begin), finish = text.indexOf(end, start);
  if (start < 0 || finish < 0) throw new Error(`Source signature changed: ${begin}`);
  return text.slice(start, finish + includeEnd);
}
const helpers = sliceBetween(source, 'function hA(', 'var hq=');
const pureLayout = sliceBetween(source, 'function({anchor:e,constrainNativeDrawWindowToDisplay', '}({anchor:I,constrainNativeDrawWindowToDisplay', 1);
const layout = vm.runInNewContext(`const hP={top:8,right:28,bottom:8,left:0},th={Zkw:16}; ${helpers}; (${pureLayout})`, {}, { timeout: 1000 });
const stackExports = {};
const stackBody = sliceBetween(stackSource, 'hhTi(e,t,n){', '},Eb1N(').slice('hhTi(e,t,n){'.length);
vm.runInNewContext(stackBody, {t: stackExports, n: {j:'348410', d: (target, unused, values) => Object.assign(target, values)}}, {timeout:1000});
const top = 1000;
const down = r => ({x:r.x, y:top-r.y-r.height, width:r.width, height:r.height});
const overlays = [];
for (const area of [{x:0,y:0,width:1000,height:800}, {x:-1000,y:-200,width:1000,height:973}]) {
  for (const x of [-20,0,400.5,900,1000]) for (const y of [0,8.5,300,650,799]) {
    for (const height of [56,184,600]) for (const previous of ['above','below']) {
      const pet = {x:area.x+x,y:area.y+y,width:112,height:121};
      const display = down(area);
      const result = layout({anchor:down(pet), displayBounds:display, mascotSize:{width:pet.width,height:pet.height},
        previousPlacement:previous==='above'?'top-end':'bottom-end', showsPetControls:false,
        traySize:{width:330,height}, viewportSize:{width:384,height:400}, nativeDrawWindowBounds:display});
      const r = result.tray;
      overlays.push({area,pet,height,previous,expected:{placement:result.placement.startsWith('top')?'above':'below',
        tray:{x:display.x+r.left,y:top-display.y-r.top-r.height,width:r.width,height:r.height}}});
    }
  }
}
const stacks = [];
for (const heights of [[56],[56,56],[92,56,56,92,56,56]]) for (const expanded of [false,true]) {
  for (const viewportHeight of [72,184,235]) for (const scrollOffset of [-10,0,65,1000]) {
    const result = stackExports.jN({expanded, items:heights.map((height,id)=>({height,id})), scrollOffset, sideSpacingPx:0,
      viewportRect:{left:0,top:0,width:330,height:viewportHeight}});
    stacks.push({heights,expanded,viewportHeight,scrollOffset,expected:result.items.map(item=>{
      const r=item.presentationRect; return {x:r.left,y:r.top,width:r.width,height:r.height};
    })});
  }
}
const data = {sources:[{path:bootstrapPath,sha256:createHash('sha256').update(source).digest('hex')},
  {path:stackPath,sha256:createHash('sha256').update(stackSource).digest('hex')}], overlays, stacks};
fs.mkdirSync(path.dirname(output),{recursive:true});
fs.writeFileSync(output,JSON.stringify(data,null,2)+'\n');
console.log(`Extracted ${overlays.length} overlay cases and ${stacks.length} stack cases into ${output}`);

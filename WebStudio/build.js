import fs from 'node:fs';
import {build} from '../WebReceiver/node_modules/esbuild/lib/main.js';
const read=f=>fs.readFileSync(f,'utf8'),write=(f,s)=>fs.writeFileSync('dist/'+f,s);
const base='../WebReceiver/';
const relay=process.env.LOCAL_RELAY==='1'?'ws://127.0.0.1:8877':'wss://pairtone-studio.pairtone-live.workers.dev';
fs.mkdirSync('dist/listen',{recursive:true});
for(const f of ['index.html','capture.js'])write(f,read(f));
for(const f of ['icon-192.png','icon-512.png','mark.svg','manifest.webmanifest','vercel.json'])fs.copyFileSync(base+f,'dist/'+f);
write('vercel.json',read(base+'vercel.json').replace(" 'wasm-unsafe-eval'","").replace('wss://pairtone-live.pairtone-live.workers.dev wss://pairtone-pcm.pairtone-live.workers.dev',relay));
write('style.css',read(base+'style.css')+'\n'+read('studio.css'));
write('listen/index.html',read(base+'index.html')
  .replace('host Mac','host').replace('How to join</button>','Help</button>')
  .replace('<nav>','<nav><a href="/">Host</a>')
  .replace(/Ask the host to open Pairtone.*?<\/li>/,'Ask the host to choose an audio source and create a room on the Pairtone homepage.</li>'));
write('sw.js',read(base+'sw.js').replace("['/','/test/',","['/listen/',").replaceAll('pairtone-shell-','studio-'));
write('manifest.webmanifest',read(base+'manifest.webmanifest').replace('"start_url": "/"','"start_url": "/listen/"'));
write('notices.txt',read(base+'notices.txt')+'\nQR Code Generator for JavaScript © 2009 Kazuhiko Arase, MIT license\n'+read('node_modules/qrcode-generator/qrcode.js').split('\n').slice(0,12).join('\n')+'\n'+read(base+'notices.txt').split('\n').slice(5,10).join('\n'));
for(const [entry,out] of [['host.js','host'],[base+'receiver.js','receiver']]){
  await build({define:{STUDIO_RELAY:JSON.stringify(relay)},entryPoints:[entry],outfile:'dist/'+out+'.js',bundle:true,minify:true,target:['chrome100','safari15']});
}

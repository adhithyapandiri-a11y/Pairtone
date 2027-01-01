const assert=require('node:assert/strict');
const {invitation,readVolume,rememberVolume}=require('./invite.js');
assert.equal(invitation('#012345'),'012345');
assert.equal(invitation('https://pairtone.vercel.app/#123456'),'123456');
for(const text of ['#1234','#1234567','#12345a','https://example.com/#123456','#123456?x'])assert.equal(invitation(text),'');
assert.equal(readVolume(),'100');
let stored=null;
globalThis.localStorage={getItem:()=>stored,setItem:(key,v)=>stored=v};
for(const v of ['0','36','100']){rememberVolume(v);assert.equal(readVolume(),v);}
stored='500';assert.equal(readVolume(),'100');
console.log('PASS: room links, leading zero, invalid codes, volume and blocked storage');

assert.equal(invitation('https://pairtone.vercel.app/test/#012345'),'012345');
const {roomRoutes,nextRoute,decodeOpus}=require('./rooms.js');
assert.equal(invitation('https://pairtone.vercel.app/test#123456'),'123456');
for(const path of ['/','/test/','/test']){
  const routes=roomRoutes(path);
  assert.equal(routes[0].format,path==='/'?'opus':'pcm');
  assert.ok(nextRoute({routes},4004));
  for(const error of [4000,4003,4008,4009,1006])assert.ok(!nextRoute({routes},error));
  assert.ok(!nextRoute({routes,id:'session'},4004));
  assert.ok(!nextRoute({routes,token:'returning'},4004));
  assert.ok(!nextRoute({routes:routes.slice(1)},4004));
}
assert.equal(roomRoutes('/listen/','wss://studio').length,1);
globalThis.location={pathname:'/listen/',origin:'https://pairtone-studio.vercel.app'};
assert.equal(invitation(location.origin+'/listen/#123456'),'123456');
assert.equal(invitation('https://pairtone.vercel.app/#123456'),'');
assert.equal(invitation('#123456'),'123456');
assert.equal(decodeOpus(new ArrayBuffer(8)),null);
assert.equal(decodeOpus(new ArrayBuffer(1285)),null);
assert.equal(decodeOpus(new ArrayBuffer(10),{decodeFrame:()=>({errors:[1]})}),null);
console.log('PASS: Mac room fallback only before join, Studio isolation, invalid Opus packets');

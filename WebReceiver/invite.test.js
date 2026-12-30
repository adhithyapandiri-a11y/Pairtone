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

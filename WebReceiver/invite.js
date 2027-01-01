export function invitation(text){
  if(/^\/listen\/?$/.test(globalThis.location?.pathname) && !text.trim().startsWith('#')){
    if(!text.trim().startsWith(location.origin+'/listen/#'))return '';
    return /^#([0-9]{6})$/.exec(text.trim().slice((location.origin+'/listen/').length))?.[1]??'';
  }
  const match=/^(?:https:\/\/pairtone(?:-listen)?\.vercel\.app\/(?:test\/?)?)?#([0-9]{6})$/.exec(text.trim());
  return match?.[1]??'';
}
export function readVolume(){
  try{
    const value=localStorage.getItem('pairtone.volume');
    if(value!==null && /^(?:100|[0-9]{1,2})$/.test(value))return value;
  }catch{}
  return '100';
}
export function rememberVolume(value){
  try{localStorage.setItem('pairtone.volume',value);}catch{}
}

// Drive the Hermes window over the DevTools port: node cdp.mjs skip|open|click <icon>|button <text>|upload
const [cmd, arg] = process.argv.slice(2)
const pages = await (await fetch('http://127.0.0.1:9222/json')).json()
const page = pages.find(p => p.type === 'page')
const ws = new WebSocket(page.webSocketDebuggerUrl)
await new Promise(r => (ws.onopen = r))
let n = 0
const wait = {}
ws.onmessage = e => {
  const m = JSON.parse(e.data)
  wait[m.id]?.(m)
}
const call = (method, params = {}) =>
  new Promise(r => {
    const id = ++n
    wait[id] = r
    ws.send(JSON.stringify({ id, method, params }))
  })
const js = async s => {
  const r = await call('Runtime.evaluate', { expression: `(async()=>{${s}})()`, awaitPromise: true, returnByValue: true })
  return r.result.exceptionDetails ? 'ERR ' + JSON.stringify(r.result.exceptionDetails.exception) : r.result.result.value
}
const press = (t, tries = 1) =>
  js(`for(let i=0;i<${tries};i++){
        const b=[...document.querySelectorAll('button')].find(b=>b.textContent.trim().startsWith(${JSON.stringify(t)}));
        if(b){b.click();return 'ok '+b.textContent}
        await new Promise(r=>setTimeout(r,1000))}
      return 'no button'`)
const code = {
  skip: async () => {
    const r = await press('Skip setup', 90)
    // The one-time "Welcome to Hermes" splash follows; Escape closes it.
    for (let i = 0; i < 4; i++) {
      await new Promise(r => setTimeout(r, 1500))
      for (const type of ['keyDown', 'keyUp'])
        await call('Input.dispatchKeyEvent', { type, key: 'Escape', code: 'Escape', windowsVirtualKeyCode: 27 })
    }
    return r
  },
  open: () =>
    js(`const seen=()=>document.querySelectorAll('[data-icon]').length;
        for(let i=0;i<45&&seen()<70;i++){if(!location.hash.startsWith('#/icon-switcher'))location.hash='#/icon-switcher';await new Promise(r=>setTimeout(r,2000))}
        return 'tiles='+seen()+' hash='+location.hash+' text='+document.body.innerText.replace(/\\n/g,' | ').slice(0,900)`),
  click: () => js(`const b=document.querySelector('[data-icon="${arg}"]');if(!b)return 'no icon';b.click();return 'ok'`),
  button: async () => {
    await js(`window.confirm=()=>true`)
    return press(arg)
  },
  upload: () =>
    js(`const c=document.createElement('canvas');c.width=600;c.height=400;const g=c.getContext('2d');
        g.fillStyle='#00c853';g.fillRect(0,0,600,400);g.fillStyle='#fff';g.fillRect(250,150,100,100);
        const b=await new Promise(r=>c.toBlob(r,'image/png'));
        const d=new DataTransfer();d.items.add(new File([b],'Ảnh của tôi.png',{type:'image/png'}));
        const i=document.querySelector('input[type=file][accept="image/png,image/jpeg,image/webp"]');
        if(!i)return 'no input';i.files=d.files;i.dispatchEvent(new Event('change',{bubbles:true}));return 'ok'`)
}
console.log(await code[cmd]())
process.exit(0)

/* Must be installed before scenario routes: no request reaches a real bridge. */
const fs=require('node:fs'),path=require('node:path');
module.exports=async function virtualMain(page,origin){
 const root=path.join(__dirname,'..','app');
 await page.route('**/*',route=>{
  const url=new URL(route.request().url());
  if(url.origin!==origin)return route.fulfill({status:404,body:''});
  const name=url.pathname==='/'?'websocket-diagnose.html':path.basename(url.pathname),file=path.join(root,name);
  if(fs.existsSync(file)&&fs.statSync(file).isFile())return route.fulfill({body:fs.readFileSync(file),contentType:name.endsWith('.html')?'text/html':name.endsWith('.css')?'text/css':name.endsWith('.js')?'text/javascript':'application/octet-stream'});
  return route.fulfill({json:{ok:true}});
 });
};

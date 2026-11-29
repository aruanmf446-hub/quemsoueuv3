// Real Web export with the first MP3 held open while the player chooses Next.
const {chromium} = require('playwright');
const assert = require('node:assert/strict');
(async () => {
 const url = new URL(process.argv[2]);
 url.searchParams.set('t19probe', '1');
 const browser = await chromium.launch({executablePath:'/usr/bin/chromium',args:['--no-sandbox','--enable-unsafe-swiftshader']});
 try {
  const page = await browser.newPage({viewport:{width:1672,height:941}});
  const errors = [];
  const songs = [];
  let first;
  page.on('pageerror', error => errors.push(error.message));
  await page.route(/\/music\/.*\.mp3/, async route => {
   songs.push(route.request().url());
   if (songs.length === 1) { first = route; return; }
   await route.continue();
  });
  await page.goto(url.href,{waitUntil:'domcontentloaded'});
  await page.locator('#boot').waitFor({state:'detached',timeout:120000});
  await page.waitForFunction(()=>window.qseSafeToUpdate,{}, {timeout:30000});
  await page.mouse.click(128,31);
  await page.waitForFunction(()=>window.QSE_PERF?.route===''&&QSE_PERF.audio_loading,{}, {timeout:30000});
  for(let i=0; !first&&i<40; i++) await page.waitForTimeout(100);
  assert(first,'first track request is being held');
  await page.mouse.click(1606,868);
  for(let i=0; songs.length<2&&i<50; i++) await page.waitForTimeout(100);
  assert(songs.length>=2&&songs[1]!==songs[0], 'next requests a distinct track before the held download finishes');
  await page.waitForFunction(()=>window.QSE_PERF?.audio_playing&&!QSE_PERF.audio_loading,{}, {timeout:30000});
  assert.equal(errors.length,0,errors.join('\n'));
  console.log('PASS: track changed and played while the first response was held');
 } finally { await browser.close(); }
})().catch(error=>{console.error(error);process.exitCode=1;});

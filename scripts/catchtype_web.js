// catchtype.com 첫 화면의 체험 입력칸(앱과 같은 엔진, 브라우저 안에서 WASM으로 돎)에 진단 사례를 창 없는 Chrome으로 쳐서
// autolang-bench와 같은 형식으로 저장함. 화면과 키보드를 쓰지 않으므로 다른 창이 맨 앞이어도 멈추지 않음.
//
//   mkdir -p /tmp/ct-deps && (cd /tmp/ct-deps && npm init -y && npm install playwright-core)
//   NODE_PATH=/tmp/ct-deps/node_modules node scripts/catchtype_web.js models/diag_cases.json models/bench/diag-catchtype-web.json
//
// 페이지와 엔진 파일을 한 번 받은 뒤로는 서버에 요청을 보내지 않음. 체험 입력칸의 단추와 키만 씀 (엔진을 따로 꺼내 쓰지 않음).
// 2026-11-02 확인: 실제 앱(0.3.0-beta.14)을 키 입력으로 잰 122건 중 120건이 같았음. 다른 2건은 채팅 자모(qt, sss)로 앱만 영어로 바꿨음.
// 사용: node run.js CASES.json OUT.json
const { chromium } = require('playwright-core');
const fs = require('fs');
const [casesPath, outPath] = process.argv.slice(2);
const cases = JSON.parse(fs.readFileSync(casesPath, 'utf8'));
(async () => {
  const b = await chromium.launch({ channel: 'chrome', headless: true });
  const p = await b.newPage();
  await p.goto('https://catchtype.com/', { waitUntil: 'networkidle' });
  const demo = p.locator('#try');
  const box = p.getByRole('textbox', { name: /데모 입력칸/ });
  const indicator = demo.locator('[data-indicator]');
  const clear = demo.getByRole('button', { name: '지우기', exact: true });
  await box.click();
  await p.waitForTimeout(2000);
  const out = [];
  for (const c of cases) {
    await clear.click();
    for (let i = 0; i < 3 && (await indicator.getAttribute('data-language')) !== c.mode; i++) {
      await indicator.click();
      await p.waitForTimeout(100);
    }
    const mode = await indicator.getAttribute('data-language');
    if (mode !== c.mode) throw new Error(`case ${c.id}: could not set mode ${c.mode}`);
    await box.click();
    // 대문자는 Shift를 함께 눌러야 엔진이 대문자로 읽음 (keyboard.type은 Shift 없이 보냄)
    for (const ch of c.keys) {
      if (/[A-Z]/.test(ch)) await p.keyboard.press(`Shift+Key${ch}`);
      else if (/[a-z]/.test(ch)) await p.keyboard.press(`Key${ch.toUpperCase()}`);
      else await p.keyboard.type(ch);
      await p.waitForTimeout(10);
    }
    await p.keyboard.press('Space');
    await p.waitForTimeout(150);
    const got = (await box.innerText()).trim();
    out.push({ ...c, got, ok: got === c.expected });
    if (out.length % 100 === 0) console.log(`${out.length}/${cases.length} ok=${out.filter(o => o.ok).length}`);
  }
  fs.writeFileSync(outPath, JSON.stringify(out, null, 1));
  console.log(`done ${out.filter(o => o.ok).length}/${out.length} -> ${outPath}`);
  await b.close();
})().catch(e => { console.error(e); process.exit(1); });

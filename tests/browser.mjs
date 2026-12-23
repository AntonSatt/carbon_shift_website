// Runs a simulation in a real browser, the way a visitor does. Charts, menus and
// the report are drawn there, so nothing else notices when one of them breaks.
const pause = (ms) => new Promise((resolve) => setTimeout(resolve, ms));
const newTab = async (tries = 40) => {
  try {
    return await fetch('http://localhost:9222/json/new?about:blank', { method: 'PUT' });
  } catch (error) {
    if (!tries) throw error;
    await pause(250);
    return newTab(tries - 1);
  }
};
const socket = new WebSocket((await (await newTab()).json()).webSocketDebuggerUrl);
await new Promise((resolve) => (socket.onopen = resolve));

const errors = [];
const waiting = new Map();
socket.onmessage = ({ data }) => {
  const { id, method, params, result } = JSON.parse(data);
  if (id) waiting.get(id)(result);
  if (method === 'Runtime.exceptionThrown') errors.push(params.exceptionDetails.exception?.description);
};
const send = (method, params = {}) =>
  new Promise((resolve) => {
    waiting.set(waiting.size + 1, resolve);
    socket.send(JSON.stringify({ id: waiting.size, method, params }));
  });
const run = async (expression) => (await send('Runtime.evaluate', { expression })).result.value;
const until = async (what, expression) => {
  for (let i = 0; i < 60; i++) {
    if (await run(expression)) return;
    await pause(250);
  }
  console.error(`Never happened: ${what}`, errors, await run('document.body.innerText'));
  process.exit(1);
};

await send('Runtime.enable');
await send('Page.enable');
// The address of the API is baked into the image. Use the one under test instead.
await send('Page.addScriptToEvaluateOnNewDocument', {
  source: `const real = fetch;
    window.fetch = (url, options) => real(String(url).replace(/^https?:.*(?=\\/api\\/)/, 'http://localhost:8000'), options);`,
});
await send('Page.navigate', { url: 'http://localhost:3000/' });

await until('the form gets its regions from the API', `!!document.querySelector('option[value="sa-east-1"]')`);
await run(`[...document.querySelectorAll('button')].find((b) => b.innerText.includes('Calculate Carbon Impact')).click()`);
await until('the report is shown', `!!document.querySelector('main h2')`);
await until('the chart of emissions is drawn', `document.querySelectorAll('.recharts-bar-rectangle path').length > 5`);
await run(`[...document.querySelectorAll('[role=tab]')].find((t) => t.innerText.includes('Monthly Cost')).focus()`);
await until('the tab with costs opens', `document.body.innerText.includes('Monthly Cost by Region')`);
await until('the page has icons', `document.querySelectorAll('svg.lucide').length > 5`);

if (errors.length) {
  console.error('Errors on the page:', errors);
  process.exit(1);
}
process.exit(0);

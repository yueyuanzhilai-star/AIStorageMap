const { app, BrowserWindow, protocol } = require('electron');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');

const root = path.dirname(__filename);
const profile = path.join(root, 'profile');
const resultPath = process.env.STORAGE_MAP_ELECTRON_FIXTURE_RESULT;
assert.equal(path.dirname(resultPath), root);
app.setPath('home', path.join(root, 'home'));
app.setPath('appData', path.join(root, 'home'));
app.setPath('temp', path.join(root, 'temp'));
app.setPath('userData', profile);
app.setPath('sessionData', profile);
app.setAppLogsPath(path.join(root, 'logs'));
app.commandLine.appendSwitch('disable-background-networking');
app.commandLine.appendSwitch('disable-component-update');
app.commandLine.appendSwitch('no-proxy-server');
app.commandLine.appendSwitch('v8-cache-options', 'code');
app.disableHardwareAcceleration();
protocol.registerSchemesAsPrivileged([{
  scheme: 'cacheproof',
  privileges: { standard: true, secure: true, supportFetchAPI: true, codeCache: true },
}]);

const functionCount = 850;
const expected = ((functionCount - 1) * functionCount) / 2;
const body = Array.from({ length: functionCount }, (_, index) => (
  `function fixture${index}() { return ${index}; } globalThis.fixtureSum += fixture${index}();`
)).join('\n');
const resources = new Map([
  ['cacheproof://fixture/index.html', { type: 'text/html', body: '<!doctype html><script src="/fixture.js"></script>' }],
  ['cacheproof://fixture/fixture.js', { type: 'application/javascript', body: 'globalThis.fixtureSum = 0;\n' + body }],
]);
const deadline = setTimeout(() => app.exit(12), 25000);

app.whenReady().then(async () => {
  protocol.handle('cacheproof', (request) => {
    const resource = resources.get(request.url);
    return resource ? new Response(resource.body, { headers: {
      'Cache-Control': 'public, max-age=3600',
      'Content-Type': resource.type,
      'Content-Security-Policy': "default-src 'none'; script-src 'self'",
    } }) : new Response(null, { status: 404 });
  });
  const window = new BrowserWindow({
    show: false,
    width: 160,
    height: 120,
    webPreferences: { offscreen: true, sandbox: true, backgroundThrottling: false },
  });
  for (let iteration = 0; iteration < 4; iteration++) {
    await window.loadURL('cacheproof://fixture/index.html');
    assert.equal(await window.webContents.executeJavaScript('globalThis.fixtureSum'), expected);
    await new Promise((resolve) => setTimeout(resolve, 250));
  }
  await new Promise((resolve) => setTimeout(resolve, 1200));
  assert.equal(app.getPath('sessionData'), profile);
  fs.writeFileSync(resultPath, JSON.stringify({
    electron: process.versions.electron,
    chromium: process.versions.chrome,
    result: expected,
  }), { flag: 'wx' });
  clearTimeout(deadline);
  window.close();
  app.quit();
}).catch(() => app.exit(11));

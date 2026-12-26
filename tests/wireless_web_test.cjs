// Optional browser-controller regression test (no real network or IPA signing).
// npm install --prefix /tmp/sayosign-web-tests jsdom
// NODE_PATH=/tmp/sayosign-web-tests/node_modules node tests/wireless_web_test.cjs
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const { JSDOM, VirtualConsole } = require('jsdom');
const html = fs.readFileSync(path.join(__dirname, '../app/Resources/WirelessTransfer.html'), 'utf8');
const requests = [], records = [], errors = [];
let authenticated = false, allowImport = false, nextFails = false, uploads = 0;
const virtualConsole = new VirtualConsole();
virtualConsole.on('jsdomError', error => errors.push(error));
const response = (status, data) => ({ status, ok: status >= 200 && status < 300, json: async () => data });
const dom = new JSDOM(html, {
  url: 'http://192.168.1.2:8080/', runScripts: 'dangerously', virtualConsole,
  beforeParse(window) {
    window.fetch = async (url, options = {}) => {
      requests.push({ url, options });
      assert.ok(url.startsWith('/api/'), 'No external requests');
      if (url === '/api/auth') {
        assert.equal(options.headers['X-SayoSign-Transfer'], '1');
        if (options.body !== '123456') return response(401, { error: 'Incorrect access code.' });
        authenticated = true;
        return response(200, { ok: true });
      }
      if (!authenticated) return response(401, { error: 'Login required.' });
      if (url === '/api/catalog') return response(200, { imported: [{name:'<img src=x>', bundleID:'example.app', version:'1'}], signed: [{id:'01234567-89AB-CDEF-0123-456789ABCDEF',name:'Signed',size:42}] });
      for (const record of records) {
        if (record.stage === 'importing' && allowImport) {
          record.stage = record.fails ? 'failed' : 'imported';
          if (record.fails) record.error = 'Invalid IPA';
        }
      }
      return response(200, records.map(({ fails, ...record }) => record));
    };
    window.XMLHttpRequest = class {
      constructor() { this.upload = {}; this.headers = {}; }
      open(method, url) { assert.equal(method, 'POST'); assert.equal(url, '/api/upload'); }
      setRequestHeader(key, value) { this.headers[key] = value; }
      send(file) {
        assert.ok(file instanceof window.File, 'Send the File directly, not an in-memory copy');
        assert.equal(this.headers['X-SayoSign-Transfer'], '1');
        assert.equal(this.headers['X-Filename'], encodeURIComponent(file.name));
        uploads++;
        const id = 'upload-' + uploads;
        records.unshift({ id, name: file.name, total: file.size, received: file.size, stage: 'importing', fails: nextFails });
        queueMicrotask(() => {
          this.upload.onprogress?.({ lengthComputable: true, loaded: file.size, total: file.size });
          this.status = 202;
          this.responseText = JSON.stringify({ id });
          this.onload();
        });
      }
    };
  }
});
const { window } = dom, document = window.document;
async function until(check) {
  const deadline = Date.now() + 6000;
  while (!check()) {
    if (Date.now() > deadline) throw new Error('Timed out waiting for browser state');
    await new Promise(resolve => setTimeout(resolve, 20));
  }
}
function login(code) {
  document.getElementById('code').value = code;
  document.getElementById('auth').dispatchEvent(new window.Event('submit', { cancelable: true }));
}
(async () => {
  try {
    await new Promise(resolve => setTimeout(resolve, 20));
    assert.equal(document.getElementById('login').hidden, false);
    assert.equal(document.getElementById('authError').textContent, '', 'First visit is not an expired session');
    login('000000');
    await until(() => document.getElementById('authError').textContent.includes('Incorrect'));
    assert.equal(document.getElementById('uploader').hidden, true);
    login('123456');
    await until(() => !document.getElementById('uploader').hidden);
    assert.equal(document.getElementById('code').value, '');
    assert.equal(window.localStorage.length, 0, 'Do not persist the access code');
    await until(() => document.querySelector('#catalog a'));
    assert.equal(document.querySelectorAll('#catalog img').length, 0, 'Catalog names are text, not HTML');
    assert.equal(document.querySelector('#catalog a').getAttribute('href'), '/api/download/01234567-89AB-CDEF-0123-456789ABCDEF');
    window.enqueue([new window.File(['x'], 'bad.zip')]);
    assert.equal(uploads, 0);
    assert.match(document.getElementById('uploadError').textContent, /IPA/);
    const name = '<img src=x onerror=alert(1)>.ipa';
    window.enqueue([new window.File(['PK-data'], name)]);
    await until(() => document.querySelector('#transfers .status').textContent.includes('Importing'));
    assert.equal(document.querySelector('#transfers .name').textContent, name);
    assert.equal(document.querySelectorAll('#transfers img').length, 0, 'Filenames are text, never HTML');
    assert.ok(!document.querySelector('#transfers .status').textContent.includes('Added to library'));
    allowImport = true;
    await until(() => document.querySelector('#transfers .status').textContent === 'Added to library');
    await until(() => !window.eval('working'));
    nextFails = true;
    window.enqueue([new window.File(['invalid'], 'broken.ipa')]);
    await until(() => document.querySelector('#transfers .status').textContent === 'Invalid IPA');
    assert.equal(document.querySelector('.retry').hidden, false, 'Import failure must offer retry, not success');
    await until(() => !window.eval('working'));
    nextFails = false;
    window.enqueue([new window.File(['plugin'], 'tweak.deb')]);
    await until(() => uploads === 3);
    await until(() => !window.eval('working'));
    assert.equal(records[0].name, 'tweak.deb');
    assert.equal(document.querySelector('#transfers .status').textContent, 'Added to plugin library');
    window.enqueue([new window.File(['zip'], 'Widget.framework.zip')]);
    await until(() => uploads === 4);
    await until(() => !window.eval('working'));
    assert.equal(records[0].name, 'Widget.framework.zip');
    assert.equal(document.querySelector('#transfers .status').textContent, 'Added to plugin library');
    authenticated = false;
    await window.refreshHistory();
    assert.equal(document.getElementById('uploader').hidden, true);
    assert.equal(document.getElementById('login').hidden, false);
    assert.equal(uploads, 4);
    assert.ok(requests.length > 0);
    assert.deepEqual(errors, []);
    console.log('Wireless browser login, upload, import-result, retry, expiry and filename-safety checks PASS');
  } finally { window.close(); }
})().catch(error => { console.error(error); process.exitCode = 1; });

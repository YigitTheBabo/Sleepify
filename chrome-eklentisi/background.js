// Sleepify'daki telefon sunucusunun portu (telefonda açtığın adresin sonundaki sayı)
const PORT = 8764;
const INSTANCE = crypto.randomUUID();
let timer = null;

async function tick() {
  const list = await chrome.downloads.search({ state: 'in_progress' });
  const items = list.slice(0, 20).map(d => ({
    id: d.id,
    name: (d.filename || d.finalUrl || d.url || '').split(/[\\/]/).pop().split('?')[0].slice(0, 150),
    done: d.bytesReceived,
    total: d.totalBytes,
    paused: d.paused
  }));
  try {
    await fetch(`http://127.0.0.1:${PORT}/api/ext`, {
      method: 'POST',
      headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify({ instance: INSTANCE, items })
    });
  } catch (e) { /* Sleepify kapalı: sessizce geç */ }
  if (items.length && !timer) timer = setInterval(tick, 2000);
  if (!items.length && timer) { clearInterval(timer); timer = null; }
}

chrome.downloads.onCreated.addListener(tick);
chrome.downloads.onChanged.addListener(tick);
chrome.runtime.onStartup.addListener(tick);
chrome.runtime.onInstalled.addListener(tick);
chrome.alarms.create('sleepify', { periodInMinutes: 0.5 });
chrome.alarms.onAlarm.addListener(tick);
tick();

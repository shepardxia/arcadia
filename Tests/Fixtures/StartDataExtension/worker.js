// What chrome.storage.local held as this launch started the extension. Never read again, as an extension that
// keeps its settings in memory (GitHub #3064).
let atStart = 'not started';
chrome.runtime.onStartup.addListener(async () => {
  const { value = 'empty' } = await chrome.storage.local.get('value');
  atStart = value;
});
chrome.runtime.onMessage.addListener((_, __, reply) => reply(atStart));

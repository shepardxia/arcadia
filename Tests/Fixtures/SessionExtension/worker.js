chrome.runtime.onMessage.addListener((message, sender, reply) => {
  (async () => {
    if (message.lock) { await chrome.storage.session.clear(); }
    if (message.keep) { await chrome.storage.session.set({ vault: message.keep }); }
    reply((await chrome.storage.session.get("vault")).vault ?? "locked");
  })();
  return true;
});

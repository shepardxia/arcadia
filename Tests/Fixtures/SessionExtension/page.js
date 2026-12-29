// ?keep=<value> stores it, ?lock=1 clears it; every page shows what the extension has.
const query = new URL(location).searchParams;
chrome.runtime.sendMessage({ keep: query.get("keep"), lock: query.get("lock") }, (vault) => {
  document.documentElement.dataset.vault = vault;
});

let port, activeTab, lastActive = 0, retryAfter = 0;
chrome.runtime.onMessage.addListener((state, sender) => {
  if (!sender.tab || Date.now() < retryAfter) return;
  if (sender.tab.id !== activeTab && !state.playing && Date.now() - lastActive < 6000) return;
  if (!port) {
    port = chrome.runtime.connectNative('local.finch.bridge');
    port.onDisconnect.addListener(() => { void chrome.runtime.lastError; port = undefined; retryAfter = Date.now()+15000; });
    port.onMessage.addListener(command => {
      if (command.tab === activeTab) chrome.tabs.sendMessage(activeTab,command).catch(() => {});
    });
  }
  activeTab = sender.tab.id;
  if (state.playing) lastActive = Date.now();
  port.postMessage({...state,tab:activeTab});
});

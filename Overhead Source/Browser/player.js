let seen = false;
function media() {
  const all = [...document.querySelectorAll('video, audio')];
  return all.find(item => !item.paused && !item.ended) || all.find(item => item.readyState >= 2);
}
async function report() {
  const item = media();
  if (!item || (!seen && item.paused)) return;
  seen = true;
  const info = navigator.mediaSession?.metadata;
  try {
    await chrome.runtime.sendMessage({title: info?.title || document.title, artist: info?.artist || location.hostname,
      album: info?.album || '', position: item.currentTime || 0, duration: Number.isFinite(item.duration) ? item.duration : 0,
      playing: !item.paused && !item.ended});
  } catch {}
}
setInterval(report, 2000);
chrome.runtime.onMessage.addListener(async command => {
  const item = media();
  if (!item || !command) return;
  if (command.action === 'playpause') {
    if (item.paused) await item.play(); else item.pause();
  } else if (command.action === 'seek' && Number.isFinite(command.position) && Number.isFinite(item.duration)) {
    item.currentTime = Math.min(item.duration, Math.max(0, command.position));
  }
  report();
});

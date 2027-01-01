// Prints one line of JSON whenever what is playing on this Mac changes.
// macOS only answers this question for its own tools, so The AiThing runs it with /usr/bin/osascript.
ObjC.import('Foundation');
ObjC.import('unistd');
function run() {
  $.NSBundle.bundleWithPath('/System/Library/PrivateFrameworks/MediaRemote.framework/').load;
  const R = $.NSClassFromString('MRNowPlayingRequest'), out = $.NSFileHandle.fileHandleWithStandardOutput;
  const P = 'kMRMediaRemoteNowPlayingInfo';
  const print = o => out.writeData($(JSON.stringify(o) + '\n').dataUsingEncoding($.NSUTF8StringEncoding));
  if (!R) { print({ error: 'not available' }); return; }
  // The app that plays. For a web page it is the browser, not the browser's helper.
  const player = () => {
    try { const c = R.localNowPlayingPlayerPath.client; return String(ObjC.unwrap(c.parentApplicationBundleIdentifier) || ObjC.unwrap(c.bundleIdentifier) || ''); } catch (e) { return ''; }
  };
  let last = '', cover = '';
  const end = Date.now() + 3600e3;                   // The AiThing starts a fresh one every hour
  while ($.getppid() !== 1 && Date.now() < end) {    // and it stops when The AiThing quits
    try {
      const item = R.localNowPlayingItem, info = item.isNil() ? null : item.nowPlayingInfo;
      const get = k => { const v = info.objectForKey(P + k); return v.isNil() ? undefined : ObjC.unwrap(v); };
      let o = {};
      if (info && !info.isNil() && get('Title')) {
        const on = !!R.localIsPlaying, at = get('Timestamp'), since = on && at ? (Date.now() - at.getTime()) / 1000 * (get('PlaybackRate') || 1) : 0;
        o = { title: String(get('Title')), artist: String(get('Artist') || ''), len: get('Duration') || 0, on, app: player() };
        const key = JSON.stringify([o, get('ElapsedTime'), at && at.getTime()]);
        const art = info.objectForKey(P + 'ArtworkData'), ask = art.isNil() ? String(get('ArtworkIdentifier') || '') : '', id = [o.title, o.artist, art.isNil() ? 0 : art.length, ask].join('|');
        if (key !== last || id !== cover) {
          last = key;
          o.pos = Math.max(0, (get('ElapsedTime') || 0) + since);
          if (id !== cover) { cover = id; o.ask = ask; o.art = art.isNil() ? '' : ObjC.unwrap(art.base64EncodedStringWithOptions(0)); }
          print(o);
        }
      } else if (last !== 'none') { last = 'none'; cover = ''; print({}); }
    } catch (e) { if (last !== String(e)) { last = String(e); print({ error: last }); } }
    delay(0.7);
  }
}

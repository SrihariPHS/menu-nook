import Foundation

/// What Nook runs inside a floating page. It reports back through `webkit.messageHandlers.nook`.
enum FloatScripts {
    /// Hosts whose requests are dropped: the ad and tracker hosts most pages load.
    static let blocked = [
        "doubleclick.net", "googlesyndication.com", "googleadservices.com", "google-analytics.com", "googletagmanager.com",
        "adservice.google.com", "amazon-adsystem.com", "adnxs.com", "criteo.com", "taboola.com", "outbrain.com",
        "scorecardresearch.com", "quantserve.com", "facebook.net", "ads-twitter.com", "analytics.twitter.com",
        "static.ads-twitter.com", "hotjar.com", "moatads.com", "rubiconproject.com", "pubmatic.com", "openx.net",
        "casalemedia.com", "adsrvr.org", "bing.com/bat", "chartbeat.com", "mixpanel.com", "segment.io", "branch.io"
    ]

    /// Moves the page at a speed. Pick the scrollable ancestor under the middle of the viewport: many feeds keep the
    /// document stationary and scroll a nested column instead.
    static func scroll(_ speed: Double) -> String {
        """
        (function(speed) {
          window.__nookStop?.(false);
          if (speed <= 0) return;
          const root = document.scrollingElement || document.documentElement;
          let node = document.elementFromPoint(innerWidth / 2, innerHeight / 2);
          while (node && node !== root) {
            if (/auto|scroll|overlay/.test(getComputedStyle(node).overflowY)
                && node.scrollHeight > node.clientHeight + 2) break;
            node = node.parentElement;
          }
          const target = node || root;
          let last = performance.now(), carry = 0, timer, stalled = 0;
          const events = ['wheel','touchstart','pointerdown','keydown','pagehide','visibilitychange'];
          function stop(notify = true) {
            clearTimeout(timer);
            events.forEach(e => window.removeEventListener(e, stop, true));
            delete window.__nookStop;
            if (notify) window.webkit.messageHandlers.nook.postMessage({type:'scrollStopped'});
          }
          window.__nookStop = stop;
          events.forEach(e => window.addEventListener(e, stop, {capture:true,passive:true}));
          function step() {
            if (document.hidden || !target.isConnected) return stop();
            const now = performance.now();
            carry += Math.min(now - last, 120) * speed / 1000;
            last = now;
            const before = target.scrollTop, delta = Math.floor(carry);
            if (delta) {
              carry -= delta;
              target.scrollTop = before + delta;
              stalled = target.scrollTop === before ? stalled + 1 : 0;
              if (stalled > 12) return stop();
            }
            timer = setTimeout(step, stalled ? 180 : Math.max(33, 1000 / speed));
          }
          step();
        })(\(speed))
        """
    }

    /// Shows only the video: the page's player (YouTube's, with its controls) or its largest
    /// <video>, filling the window; everything else is hidden. Re-applied when a single-page site
    /// (YouTube) moves to another video.
    static let isolate = """
    (function(){
      if (window.__nookIso) return; window.__nookIso = true;
      var css = document.createElement('style');
      css.textContent = 'html.nook-video,html.nook-video body{overflow:hidden!important;background:#000!important}'
        + 'html.nook-video *{visibility:hidden!important}'
        + 'html.nook-video .nook-target,html.nook-video .nook-target *{visibility:visible!important}'
        + 'html.nook-video .nook-target{position:fixed!important;left:0!important;top:0!important;width:100vw!important;height:100vh!important;max-width:none!important;max-height:none!important;margin:0!important;z-index:2147483647!important;background:#000!important;transform:none!important}'
        + 'html.nook-video .nook-target video{position:fixed!important;width:100vw!important;height:100vh!important;left:0!important;top:0!important;object-fit:contain!important}'
        + 'html.nook-video .nook-target .html5-video-container{width:100%!important;height:100%!important}'
        + 'html.nook-video .nook-up{transform:none!important;filter:none!important;contain:none!important;will-change:auto!important;perspective:none!important}'
        // The site's own controls and overlays: Nook draws its own.
        + 'html.nook-video .nook-target :is(.ytp-chrome-top,.ytp-chrome-bottom,.ytp-gradient-top,.ytp-gradient-bottom,.ytp-large-play-button,.ytp-pause-overlay,.ytp-watermark,.ytp-ce-element,.ytp-cards-teaser,.ytp-cards-button,.ytp-paid-content-overlay,.branding-img-container,.ytp-suggested-action,.ytp-autonav-endscreen-countdown-overlay,.html5-endscreen,.ytp-show-cards-title,.ytp-overflow-button,.ytp-tooltip,.ytp-bezel,.ytp-bezel-text-wrapper,.ytp-doubletap-ui-legacy,.ytp-contextmenu){display:none!important}'
        + 'html.nook-video video::-webkit-media-controls{display:none!important}';
      document.documentElement.appendChild(css);
      function vid(){ var t=document.querySelector('.nook-target'); if(!t) return document.querySelector('video'); return t.tagName==='VIDEO'?t:t.querySelector('video') }
      window.__nookVid = vid;
      var evs=['timeupdate','play','pause','ratechange','volumechange','durationchange','seeked','loadedmetadata'], watched=null, wantsState=false;
      function send(type){ window.webkit.messageHandlers.nook.postMessage({type:type}) }
      function isAd(){ return !!document.querySelector('.nook-target.ad-showing') }
      function post(){ var v=vid(); if(!v) return;
        window.webkit.messageHandlers.nook.postMessage({type:'state',t:v.currentTime||0,d:isFinite(v.duration)?v.duration:-1,paused:v.paused,rate:v.playbackRate,muted:v.muted,ad:isAd()}) }
      var requestedRate=null;
      function applyRate(v,rate){
        try { v.playbackRate=rate; v.defaultPlaybackRate=v.playbackRate } catch(e) {}
        return v.playbackRate===rate;
      }
      window.__nookSetRate=function(rate){
        var v=vid();
        if(v && !isAd() && applyRate(v,rate)) requestedRate=rate;
        if(watched) post();
      };
      var changesOnly=false;
      window.__nookWatch=function(on,compact){
        var v=on?vid():null;
        if(watched===v && wantsState===on && changesOnly===!!compact) return;
        wantsState=on; changesOnly=!!compact;
        if(watched){ evs.forEach(function(e){watched.removeEventListener(e,post)}); watched=null }
        if(v){ watched=v; (changesOnly?['play','pause']:evs).forEach(function(e){v.addEventListener(e,post)}); post() }
      };
      // YouTube ads: press Skip as soon as it appears (a one-second check runs only during an ad).
      var adTimer=null, adObserver=null, adPlayer=null;
      function watchAds(t){
        var p=t.matches('.html5-video-player')?t:null;
        if(p===adPlayer) return;
        if(adObserver) adObserver.disconnect();
        clearInterval(adTimer); adTimer=null; adPlayer=p;
        if(!p) return;
        var wasAd=false;
        function changed(){
          var ad=p.classList.contains('ad-showing');
          if(ad===wasAd) return;
          wasAd=ad;
          if(ad){
            adTimer=setInterval(function(){
              if(!p.isConnected){ clearInterval(adTimer); adTimer=null; return }
              var b=p.querySelector('.ytp-skip-ad-button,.ytp-ad-skip-button,.ytp-ad-skip-button-modern');
              if(b) b.click();
            },1000);
          }else{
            clearInterval(adTimer); adTimer=null;
            var v=vid(); if(v && requestedRate!==null) applyRate(v,requestedRate);
          }
          if(watched) post();
        }
        adObserver=new MutationObserver(changed);
        adObserver.observe(p,{attributes:true,attributeFilter:['class']});
        changed();
      }
      function pick(){
        var p = document.querySelector('.html5-video-player');
        if (p && p.querySelector('video')) return p;
        var best=null, area=0;
        document.querySelectorAll('video').forEach(function(v){var r=v.getBoundingClientRect();var a=r.width*r.height;if(a>area){area=a;best=v}});
        return best;
      }
      var target=null, activeVideo=null, readyVideo=null, retry=null, deadline=0;
      function ready(v){
        if(v!==vid() || v===readyVideo) return;
        readyVideo=v;
        clearTimeout(retry);
        if(requestedRate!==null && !isAd()) applyRate(v,requestedRate);
        send('ready');
        if(watched) post();
      }
      function awaitVideo(v){
        clearTimeout(retry);
        if(v.error){ readyVideo=null; send('mediaError'); return }
        if(v.readyState>=2){ ready(v); return }
        retry=setTimeout(function(){
          if(v!==vid()){ findPlayer(); return }
          if(v.readyState>=2) ready(v);
          else send('mediaError');
        },Math.max(0,deadline-performance.now()));
      }
      function play(v,explicit){
        var p=v.play();
        if(p&&p.catch) p.catch(function(e){
          if(!explicit || v!==vid() || !v.paused || e.name==='AbortError') return;
          clearTimeout(retry); readyVideo=null;
          send('mediaError');
        });
      }
      window.__nookTogglePlay=function(){
        var v=vid(); if(!v) return;
        if(v.paused) play(v,true); else v.pause();
      };
      function apply(){
        var t=pick(); if(!t) return null;
        if(t!==target){
          if(target){
            target.classList.remove('nook-target');
            document.querySelectorAll('.nook-up').forEach(function(e){e.classList.remove('nook-up')});
          }
          target=t;
          t.classList.add('nook-target');
          for(var a=t.parentElement; a; a=a.parentElement) a.classList.add('nook-up');
          document.documentElement.classList.add('nook-video');
          window.dispatchEvent(new Event('resize'));
          watchAds(t);
        }
        var v=vid();
        if(!v || v===activeVideo) return v;
        activeVideo=v; readyVideo=null;
        send('loading');
        v.controls=false;
        if(wantsState) window.__nookWatch(true,changesOnly);
        reportSize(v);
        if(v.paused && !v.error) play(v,false);
        return v;
      }
      function reportSize(v){
        if(v.videoWidth) window.webkit.messageHandlers.nook.postMessage({type:'size',w:v.videoWidth,h:v.videoHeight});
      }
      // Search only until there is a player. Then use media events and a single deadline.
      function findPlayer(){
        clearTimeout(retry);
        var v=apply();
        if(v){ awaitVideo(v); return }
        if(performance.now()>=deadline){
          send('missing');
          return;
        }
        retry=setTimeout(findPlayer,250);
      }
      function discover(){
        deadline=performance.now()+10000;
        findPlayer();
      }
      function mediaArrived(e){
        var v=e.target;
        if(v.tagName!=='VIDEO') return;
        if(v!==activeVideo || v!==vid()){
          if(vid()===activeVideo && activeVideo && !activeVideo.error && v!==vid()) return;
          if(apply()!==v) return;
          deadline=performance.now()+10000;
          awaitVideo(v);
        }
        if(e.type==='loadstart'){
          readyVideo=null;
          deadline=performance.now()+10000;
          send('loading');
          awaitVideo(v);
        }else if(e.type==='error'){
          clearTimeout(retry); readyVideo=null;
          send('mediaError');
        }else{
          if(e.type==='loadedmetadata') reportSize(v);
          if(v.readyState>=2) ready(v);
        }
      }
      ['loadstart','loadedmetadata','loadeddata','canplay','playing','error'].forEach(function(e){
        document.addEventListener(e,mediaArrived,true);
      });
      window.addEventListener('yt-navigate-finish',function(){
        clearTimeout(retry);
        retry=setTimeout(discover,300);
      });
      discover();
    })();
    """

    /// Sends the captions showing on the page to Nook, so it can draw them where you like.
    /// YouTube: watches only its caption box (not the whole page). Other sites: a <video>'s text
    /// tracks, set to "hidden" so they fire events without being drawn.
    static func captions(hideSite: Bool) -> String {
        """
        (function(){
          if (window.__nookCap) return; window.__nookCap = true;
          var hide = \(hideSite ? "true" : "false");
          var last = null;
          function send(t){ t = (t||'').trim(); if (t===last) return; last=t; window.webkit.messageHandlers.nook.postMessage({type:'cue',text:t}) }
          var s=document.createElement('style'); s.textContent='.ytp-caption-window-container,.caption-window,video::cue{opacity:0!important}'; document.documentElement.appendChild(s); s.disabled=!hide;
          var hooked=[];
          window.__nookCapHide=function(h){ hide=h; s.disabled=!h; hooked.forEach(function(tr){ if(tr.mode!=='disabled') tr.mode=h?'hidden':'showing' }) };
          function ytText(box){
            var lines = box.querySelectorAll('.caption-visual-line');
            if (lines.length) return Array.prototype.map.call(lines,function(l){return l.textContent}).join('\\n');
            return Array.prototype.map.call(box.querySelectorAll('.ytp-caption-segment'),function(s){return s.textContent}).join(' ');
          }
          function watchYT(){
            var player = document.querySelector('.html5-video-player'); if (!player) return false;
            try { if (player.isSubtitlesOn && !player.isSubtitlesOn() && player.toggleSubtitlesOn) player.toggleSubtitlesOn() } catch(e) {}
            var box = player.querySelector('.ytp-caption-window-container');
            if (!box) { new MutationObserver(function(m,o){ var b=player.querySelector('.ytp-caption-window-container'); if(b){o.disconnect(); observe(b)} }).observe(player,{childList:true}); return true }
            observe(box); return true;
          }
          function observe(box){ send(ytText(box)); new MutationObserver(function(){ send(ytText(box)) }).observe(box,{childList:true,subtree:true,characterData:true}) }
          function watchTracks(){
            var v = document.querySelector('video'); if (!v) return false;
            // One track: the one showing, else the first subtitles or captions track.
            function ok(tr){ return tr.kind==='subtitles'||tr.kind==='captions' }
            function hook(tr){ if (hooked.length||!ok(tr)) return; hooked.push(tr); tr.mode = hide ? 'hidden' : 'showing';
              tr.addEventListener('cuechange',function(){ var c=tr.activeCues||[]; send(Array.prototype.map.call(c,function(x){return x.text}).join('\\n').replace(/<[^>]+>/g,'')) }) }
            var all = Array.prototype.filter.call(v.textTracks, ok);
            var pick = all.filter(function(t){return t.mode==='showing'})[0] || all[0];
            if (pick) hook(pick);
            v.textTracks.addEventListener && v.textTracks.addEventListener('addtrack', function(e){ hook(e.track) });
            return true;
          }
          var tries=0;
          (function wait(){ if (watchYT() || watchTracks() || ++tries > 40) return; setTimeout(wait, 300) })();
        })();
        """
    }
}

import Foundation

/// Self-contained, read-only companion. All user strings enter as data, never
/// markup. Relative media paths and a restrictive CSP allow offline playback.
enum ReviewPage {
    static func html(json: Data) -> String {
        #"""
        <!doctype html>
        <html lang="en"><head>
        <meta charset="utf-8">
        <meta name="viewport" content="width=device-width,initial-scale=1">
        <meta http-equiv="Content-Security-Policy" content="default-src 'none'; style-src 'unsafe-inline'; script-src 'unsafe-inline'; img-src 'self' file:; media-src 'self' file:; base-uri 'none'; form-action 'none'">
        <title>Clip4X • Offline review</title>
        <style>
        :root{color-scheme:dark;--ink:#f1f3f4;--dim:#acb1ba;--muted:#848b96;--surface:#1b1d21;--line:#303338;--green:#89e1ca;--amber:#ffc76d;--mono:ui-monospace,"SFMono-Regular","DejaVu Sans Mono",monospace}
        *{box-sizing:border-box}
        body{margin:0;background:#121416;color:var(--ink);font:13px -apple-system,BlinkMacSystemFont,"Segoe UI",Arial,sans-serif}
        button,a{font:inherit;color:inherit;background:transparent;border:0;cursor:pointer;padding:0;text-decoration:none;text-align:left}
        button:hover,a:hover{color:white;background:#32353a}
        button:focus-visible,a:focus-visible,input:focus-visible{outline:2px solid var(--green);outline-offset:2px}
        h1,h2,p{margin:0}h1{font-size:15px;font-weight:600}h2{font-size:12px;font-weight:600;letter-spacing:.15px}
        small,.sub{color:var(--dim);font-size:12px;line-height:1.55}
        .num,time{font:11px var(--mono);font-variant-numeric:tabular-nums;letter-spacing:0}
        .row{display:flex;align-items:center;gap:10px}.grow{flex:1;min-width:0}.end{margin-left:auto}
        .dim{color:var(--dim)}.green{color:var(--green)}.amber{color:var(--amber)}
        .ellipsis{display:block;overflow:hidden;text-overflow:ellipsis;white-space:nowrap}
        .icon{height:17px;width:17px;flex:none;vertical-align:middle}
        .chip{padding:7px 11px;border:1px solid #3a3d44;border-radius:6px;white-space:nowrap;font-size:12px;font-weight:550}
        .accent{background:var(--green);border-color:var(--green);color:#0c2d27}
        .accent:hover{background:#a9efdc;color:#0c2d27}
        #app{height:100vh;height:100dvh;min-height:690px;display:grid;grid-template-rows:56px minmax(0,1fr) 216px}
        header{padding:0 18px;background:#202226;border-bottom:1px solid #101113}
        .brand{display:flex;align-items:center;gap:9px;font-size:17px;letter-spacing:-.4px;font-weight:680}
        .brand svg{width:25px;height:25px}
        .divider{width:1px;height:19px;background:#42444a;margin:0 7px}
        .local{font-size:12px;color:var(--dim)}
        main{display:grid;grid-template-rows:minmax(0,1fr);grid-template-columns:clamp(224px,19vw,294px) minmax(0,1fr) clamp(256px,21vw,324px);min-height:0}
        aside{background:var(--surface);overflow-y:auto;scrollbar-width:thin;scrollbar-color:#3d4045 transparent}
        #library{border-right:1px solid #0c0e10}
        #inspector{border-left:1px solid #0c0e10}
        .block{padding:17px 16px;border-bottom:1px solid var(--line)}
        .section{margin-bottom:13px;color:var(--ink)}
        .tag{font-size:10px;font-weight:600;letter-spacing:1.4px;text-transform:uppercase;color:var(--dim)}
        .cut{display:flex;align-items:center;gap:12px;padding:9px;border-radius:6px;width:100%;margin-bottom:4px;border:1px solid transparent}
        .cut.active{background:#223736;border-color:#50706a}
        .cut img{width:61px;height:53px;object-fit:contain;background:#0f1214;border-radius:3px}
        .cut b{font-size:13px;font-weight:550;margin-bottom:7px;display:-webkit-box;-webkit-line-clamp:2;-webkit-box-orient:vertical;white-space:normal;overflow-wrap:anywhere}
        .cut .num{font-size:10px;color:var(--dim)}
        #chapters button{padding:9px 6px;width:100%;line-height:1.4;font-size:12px;border-radius:4px}
        #chapters time{color:var(--dim)}#chapters .here{color:var(--green);background:#242b2d}
        #chapters .here time{color:var(--green)}
        #view{display:grid;min-height:0;grid-template-rows:38px minmax(0,1fr) 58px;min-width:0;position:relative;background:#0c0e10}
        .vtop{background:#17191c;border-bottom:1px solid #22252a;padding:0 16px;font-size:12px}
        #picture{display:flex;align-items:center;justify-content:center;min-height:0;min-width:0;overflow:hidden;padding:10px 14px}
        #movie{display:block;width:100%;height:100%;object-fit:contain;background:#0c0e10;cursor:pointer}
        #movie:fullscreen{width:100%;height:100%}
        #msg{position:absolute;left:15%;right:15%;top:40%;text-align:center;font-size:14px;color:var(--amber)}
        #transport{display:grid;grid-template-columns:1fr auto 1fr;align-items:center;padding:0 16px;color:#d8dce2;border-top:1px solid #26292d;background:#191b1f}
        #transport .row{gap:4px}#tc{font:14px var(--mono);color:var(--ink)}
        .soft{display:inline-grid;place-items:center;width:30px;height:30px;border-radius:5px}
        .play{width:36px;height:36px;border-radius:50%;background:#edf1f0;color:#15171a;margin:0 6px}
        .play:hover{background:var(--green);color:#101413}
        .pair{display:grid;grid-template-columns:1fr 1fr;gap:8px;margin:10px 0}
        .pair img{width:100%;height:clamp(114px,19vh,188px);object-fit:contain;background:#0e1011;display:block;border-radius:4px;outline:1px solid var(--line)}
        .pair button{min-width:0;border-radius:5px}
        .pair button:hover img{outline:1px solid var(--green)}
        .pair .num{font-size:10px;color:var(--dim)}
        .pair strong{display:block;margin:8px 0 4px;font-size:12px;font-weight:500}
        .kv{display:flex;gap:12px;justify-content:space-between;margin:9px 0;color:var(--dim);font-size:12px}
        .kv b{font-weight:500;color:var(--ink);text-align:right}
        .links{display:flex;gap:10px;flex-wrap:wrap;margin-top:14px}
        .links a,.links button{color:var(--green);font-size:12px;font-weight:500;padding:4px 0}
        .links a:hover,.links button:hover{background:transparent;text-decoration:underline}
        #ranges button{padding:8px 5px;width:100%;border-radius:4px}
        #ranges .num{margin-top:6px;color:var(--dim);font-size:10.5px}
        #ranges .here{background:#282d31;color:var(--green)}
        footer{background:#17191c;position:relative;border-top:1px solid #36393e;min-width:0}
        #tools{height:41px;padding:0 20px;gap:14px;font-size:12px;border-bottom:1px solid #292c31}
        #keys{font-size:11px;color:var(--dim)}
        #scroll{overflow-x:auto;overflow-y:hidden;scrollbar-width:thin;scrollbar-color:#42474f transparent;padding:0 22px}
        #lane{position:relative;min-width:100%;height:158px;touch-action:none;cursor:crosshair;user-select:none}
        #ruler{height:30px;position:relative;color:#939ba5;pointer-events:none}
        #ruler i{position:absolute;top:21px;width:1px;height:5px;background:#484d53}
        #ruler time{font-size:10px;position:absolute;top:5px;white-space:nowrap}
        #strip{position:absolute;top:34px;width:100%;display:flex;background:#122228;border-radius:5px;overflow:hidden}
        #strip img{flex:1 1 0;width:0;height:58px;object-fit:cover;object-position:center 25%;opacity:.94;pointer-events:none}
        #wave{width:100%;height:43px;position:absolute;top:92px;display:block;background:#143839;border-radius:0 0 4px 4px}
        #parts{position:absolute;inset:34px 0 23px;display:flex;gap:0}
        .segment{position:relative;border:2px solid #607d80;border-radius:5px;min-width:0;overflow:hidden}
        .segment.selected{border-color:var(--green)}
        .segment b{position:absolute;top:4px;left:5px;padding:3px 6px;font:11px -apple-system,Arial,sans-serif;background:#101617ed;border-radius:3px;white-space:nowrap;max-width:95%;overflow:hidden;text-overflow:ellipsis}
        #needle{position:absolute;top:17px;bottom:9px;width:2px;background:var(--amber);pointer-events:none;box-shadow:0 0 1px #121416}
        #needle:before{content:"";position:absolute;top:0;left:-5px;border-top:9px solid var(--amber);border-left:6px solid transparent;border-right:6px solid transparent}
        #zoom{width:82px;accent-color:var(--green);height:12px}
        dialog{width:min(520px,calc(100vw - 32px));max-height:85vh;background:#202226;border:1px solid #444950;border-radius:10px;padding:22px;color:var(--ink);box-shadow:0 16px 72px #0008;overflow-wrap:anywhere}
        dialog::backdrop{background:#06080abb}dialog h2{font-size:16px}dialog .tag{margin:19px 0 10px}
        dialog p{line-height:1.55}#titles>div{padding:8px 0;border-bottom:1px solid var(--line)}
        #titles span{color:var(--green);font:11px var(--mono);margin-right:10px}
        #copyText{white-space:pre-wrap;background:#15171a;padding:14px;border-radius:6px;user-select:all;font-size:14px;line-height:1.55}
        #checkQuote{margin:12px 0 0;color:var(--green);font:11px var(--mono)}
        dialog .bottom{margin-top:18px}
        @media(max-width:1100px){#keys,#spec,.local{display:none}#transport{padding:0 8px}#transport .row{gap:0}#partcount{display:none}}
        @media(max-width:900px){#app{height:auto;display:flex;flex-direction:column;min-height:0}header{min-height:52px;padding:0 12px}.brand{font-size:15px}.wide,.divider{display:none}main{display:contents}#view{order:1;height:clamp(350px,82vh,800px)}footer{order:2}#library{order:3}#inspector{order:4}#picture{padding:6px}#tc{font-size:12px}#transport{grid-template-columns:auto 1fr auto}#transport .row{justify-content:center}#tools{padding:0 12px;gap:9px}#scroll{padding:0 12px}.pair img{height:240px}.block{padding:15px}#cutList{display:flex;flex-wrap:wrap}.cut{flex:1;min-width:160px}#project{font-size:13px}.soft{width:26px}.play{width:32px;height:32px}.chip{padding:7px 8px}.num{font-size:10px}}
        @media(max-width:900px){#view.landscape{height:clamp(280px,calc(56.25vw + 108px),680px)}}
        @media(max-width:480px){#cutList .cut{min-width:100%;padding:8px}#cutList .cut img{height:38px;width:44px}}
        </style></head>
        <body><div id="app">
          <header class="row">
            <span class="brand"><svg viewBox="0 0 28 28" fill="none" aria-hidden="true"><path d="M3 6h14l-5 7H3zM3 15h8l-5 7H3zM14 15h11v7H9zM20 6h5v7H15z" fill="#89e1ca"/></svg>Clip4X</span>
            <span class="local">Offline review</span><span class="divider"></span>
            <h1 class="grow ellipsis" id="project"></h1>
            <a class="chip wide" href="episode.md" download>Episode notes</a>
            <a class="chip wide" href="timeline.fcpxml" download>Timeline XML</a>
            <a class="chip accent row" id="save" download>Save MP4</a>
          </header>
          <main>
            <aside id="library">
              <section class="block"><div class="row section"><h2>Approved cuts</h2><span id="total" class="num end dim"></span></div><div id="cutList"></div></section>
              <section class="block"><div class="row section"><h2>Chapters &amp; notes</h2></div><div id="chapters"></div></section>
              <section class="block"><div class="tag section">Original media</div><b class="ellipsis" id="source"></b>
                <p class="sub" style="margin-top:7px">The editable timeline references the local recording. Relink it if the file has moved.</p>
                <div class="links"><a href="episode.json" download>Manifest</a><a href="timeline.fcpxml" download>FCPXML</a></div>
              </section>
            </aside>
            <section id="view">
              <div class="row vtop"><span id="active" class="ellipsis grow"></span><span class="num dim" id="spec"></span><span class="green">✓ Approved</span></div>
              <div id="picture"><video id="movie" preload="auto" playsinline aria-label="Approved edit"></video><span role="alert" id="msg"></span></div>
              <div id="transport">
                <time id="tc">00:00:00:00</time>
                <div class="row"><button id="prev" class="soft" title="Previous edit ["></button><button id="back" class="soft" title="Back one frame ←"></button><button id="play" class="soft play" title="Play or pause · Space"></button><button id="next" class="soft" title="Forward one frame →"></button><button id="skip" class="soft" title="Next edit ]"></button></div>
                <div class="row end"><button id="sound" class="soft" title="Mute or unmute"></button><button id="full" class="soft" title="Full screen"></button></div>
              </div>
            </section>
            <aside id="inspector">
              <section class="block" id="evidence"><div class="row section"><h2>Screen change</h2><time id="event" class="end amber"></time></div>
                <div class="pair"><button id="before"><img alt="Earlier reviewed frame"><strong>Before</strong><time class="num"></time></button><button id="after"><img alt="Later reviewed frame"><strong>After</strong><time class="num"></time></button></div>
                <p class="sub" id="held"></p>
              </section>
              <section class="block"><div class="row section"><h2>Source ranges</h2><span class="num end dim" id="srcTC"></span></div><div id="ranges"></div></section>
              <section class="block"><h2 class="section">Delivery</h2><div id="details"></div><div class="links"><a id="poster" download>Thumbnail</a><a id="srt" download>Captions</a><button id="draft">Copy &amp; titles</button></div></section>
            </aside>
          </main>
          <footer><div class="row" id="tools"><h2>Timeline</h2><span class="dim" id="partcount"></span><span class="num" id="duration"></span>
            <span class="end" id="keys">Space to play &nbsp; · &nbsp; ← → step &nbsp; · &nbsp; [ ] edits</span>
            <label class="row dim" style="margin-left:auto">Zoom <input type="range" id="zoom" min="1" max="6" step=".25" value="1"></label>
          </div>
          <div id="scroll"><div id="lane" role="slider" tabindex="0" aria-label="Timeline position" aria-valuemin="0">
            <div id="ruler"></div><div id="strip"></div><canvas id="wave"></canvas><div id="parts"></div><div id="needle"></div>
          </div></div></footer>
        </div>
        <dialog id="outline" aria-labelledby="outlineTitle">
          <div class="row"><h2 id="outlineTitle" class="grow">Episode copy</h2><button class="chip" id="dismiss">Close</button></div>
          <div class="tag">Title options</div><div id="titles"></div>
          <div class="tag">Suggested social copy</div><p id="copyText"></p><button id="checkQuote" hidden></button>
          <div class="row bottom"><a class="chip" href="episode.md" download>All notes</a>
            <span id="copied" class="sub grow" role="status"></span><button class="chip accent" id="copy">Copy text</button>
          </div>
        </dialog>
        <script>
        'use strict';
        const data=JSON.parse(new TextDecoder().decode(Uint8Array.from(atob('\#(json.base64EncodedString())'),c=>c.charCodeAt(0))));
        const $=id=>document.getElementById(id), movie=$('movie'),lane=$('lane');
        const add=(target,tag,cls='',text='')=>{const el=document.createElement(tag);el.className=cls;el.textContent=text;target.append(el);return el};
        const icon=(id,d,solid=false)=>{
          const el=$(id);el.setAttribute('aria-label',el.title);
          el.innerHTML='<svg class="icon" viewBox="0 0 24 24" fill="'+(solid?'currentColor':'none')+'" stroke="currentColor" stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true"><path d="'+d+'"/></svg>';
        };
        const pad=x=>String(x).padStart(2,'0'), tc=f=>[Math.floor(f/108000),Math.floor(f/1800)%60,Math.floor(f/30)%60,Math.floor(f)%30].map(pad).join(':');
        const clock=f=>tc(f).slice(f>=108000?0:3,8), ratio=c=>c.width>c.height?'16:9':'9:16';
        let c, scrubbing=false;
        const frame=()=>Math.max(0,Math.min(c.frames-1,Math.floor(movie.currentTime*30+.01)));
        const outline=$('outline');
        $('draft').onclick=()=>{
          movie.pause();$('titles').replaceChildren();$('copied').textContent='';
          c.titles.forEach((title,i)=>{const row=add($('titles'),'div');add(row,'span','',pad(i+1));row.append(document.createTextNode(title))});
          $('copyText').textContent=c.social;
          const quote=$('checkQuote'),row=c.ranges.find(r=>c.quoteSource>=r.start&&c.quoteSource<r.end);
          quote.hidden=!row;
          if(row){
            quote.textContent='Check quote · source '+tc(c.quoteSource);
            quote.onclick=()=>{outline.close();seek(row.offset+c.quoteSource-row.start);$('view').scrollIntoView({block:'nearest'})}
          }
          outline.showModal();
        };
        $('dismiss').onclick=()=>outline.close();
        $('copy').onclick=async()=>{
          try{await navigator.clipboard.writeText(c.social);$('copied').textContent='Copied'}
          catch{
            const range=document.createRange();range.selectNodeContents($('copyText'));
            const selection=getSelection();selection.removeAllRanges();selection.addRange(range);
            $('copied').textContent='Selected · use Copy'
          }
        };
        function seek(f){movie.pause();movie.currentTime=Math.max(0,Math.min(c.frames-1,Math.round(f)))/30;refresh()}
        function reveal(f){seek(f);$('view').scrollIntoView({block:'nearest'})}
        function toggle(){if(movie.paused){if(movie.ended)movie.currentTime=0;movie.play().catch(()=>{$('msg').textContent='Open the approved MP4 in a compatible local player.'})}else movie.pause()}
        function jump(direction){const f=frame(),p=c.ranges.map(r=>r.offset);seek(direction>0?(p.find(x=>x>f)??c.frames-1):([...p].reverse().find(x=>x<f)??0))}
        function refresh(){
          const f=frame(),i=c.ranges.findIndex(r=>f>=r.offset&&f<r.offset+r.end-r.start);
          $('tc').textContent=tc(f);$('needle').style.left=f/c.frames*100+'%';
          lane.setAttribute('aria-valuenow',f);lane.setAttribute('aria-valuetext',tc(f));
          if(i>=0){const r=c.ranges[i];$('srcTC').textContent=tc(f-r.offset+r.start)}
          Array.from($('parts').children).forEach((v,j)=>v.classList.toggle('selected',j===i));
          Array.from($('ranges').children).forEach((v,j)=>v.classList.toggle('here',j===i));
          Array.from($('chapters').children).forEach((v,j)=>v.classList.toggle('here',c.chapters[j].frame<=f&&(!c.chapters[j+1]||c.chapters[j+1].frame>f)));
          if(!movie.paused){const x=f/c.frames*lane.clientWidth,s=$('scroll');if(x>s.scrollLeft+s.clientWidth-44||x<s.scrollLeft)s.scrollLeft=Math.max(0,x-50)}
        }
        function redraw(){
          if(!c)return;
          const w=lane.clientWidth,h=43,canvas=$('wave'),ctx=canvas.getContext('2d');
          const pixel=Math.min(2,devicePixelRatio||1,15000/Math.max(1,w));
          canvas.width=Math.round(w*pixel);canvas.height=Math.round(h*pixel);ctx.scale(pixel,pixel);
          ctx.fillStyle='#6bc3b3';
          for(let x=0;c.peaks.length&&x<w;x+=3){const idx=Math.min(c.peaks.length-1,Math.floor(x/w*c.peaks.length));
            const a=Math.max(1,Math.sqrt((c.peaks[idx]||0)/255)*h*.48);ctx.fillRect(x,h/2-a,1.7,a*2)}
          const ruler=$('ruler');ruler.replaceChildren();
          const step=[3,6,15,30,60,150,300,450,900,1800,3600,9000,18000,36000,108000,216000].find(x=>x*w/c.frames>=86)||216000;
          for(let f=0;f<c.frames;f+=step){const x=f/c.frames*w;
            if(x<w-70)add(ruler,'time','',step<30?tc(f).slice(3):clock(f)).style.left=x+'px';
            for(let k=0;k<5;k++){const xx=x+k*step*w/c.frames/5;if(xx<w)add(ruler,'i').style.left=xx+'px'}}
          refresh();
        }
        function load(i){
          movie.pause();c=data.cuts[i];const dir=c.folder+'/';
          $('view').classList.toggle('landscape',c.width>c.height);
          $('msg').textContent='';$('active').textContent=c.name;$('spec').textContent=c.width+' × '+c.height+'   /   30 fps';
          $('save').href=dir+'approved.mp4';$('save').download=c.name+'.mp4';$('poster').href=dir+'thumbnail.png';
          $('srt').href=dir+'captions.srt';$('srt').hidden=!c.srt;
          $('duration').textContent=tc(c.frames)+'  duration';$('partcount').textContent=c.ranges.length+(c.ranges.length===1?' clip':' clips');
          $('sound').style.display=c.audio?'':'none';
          movie.onloadedmetadata=()=>{if(c===data.cuts[i]){seek(0);redraw()}};
          movie.src=dir+'approved.mp4';movie.poster=dir+'thumbnail.png';
          Array.from($('cutList').children).forEach((b,j)=>{b.classList.toggle('active',i===j);b.setAttribute('aria-pressed',i===j)});
          ['chapters','ranges','parts','strip','details'].forEach(id=>$(id).replaceChildren());
          for(const ch of c.chapters){const b=add($('chapters'),'button','row');add(b,'time','',tc(ch.frame).slice(ch.frame>=108000?0:3));add(b,'span','',ch.title);b.onclick=()=>reveal(ch.frame);b.title='Source '+tc(ch.source)}
          for(const r of c.ranges){const b=add($('ranges'),'button');add(b,'span','ellipsis',r.label);add(b,'div','num',tc(r.start)+' – '+tc(r.end));b.onclick=()=>reveal(r.offset);
            const seg=add($('parts'),'div','segment');seg.style.width=100*(r.end-r.start)/c.frames+'%';add(seg,'b','',r.label)}
          for(let k=0;k<c.tiles;k++){const img=add($('strip'),'img');img.src=dir+'tile-'+k+'.jpg';img.alt=''}
          const ev=c.evidence;$('evidence').hidden=!ev;
          if(ev){$('event').textContent=tc(ev.cue);$('held').textContent='Held for '+(ev.held/30).toFixed(1)+' s in this edit. Select either frame to inspect the change.';
            for(const key of ['before','after']){const b=$(key);b.querySelector('img').src=dir+key+'.jpg';b.querySelector('time').textContent=tc(key==='before'?ev.sourceBefore:ev.sourceAfter);b.onclick=()=>reveal(ev[key])}}
          for(const [title,value] of [['Frame',ratio(c)+' · '+c.width+' × '+c.height],['Audio',c.audio?'AAC':'Video only'],['Captions',c.captions?'Burned in':c.srt?'Sidecar':'None'],['SHA-256',c.sha256.slice(0,12)+'…']]){
            const row=add($('details'),'div','kv');add(row,'span','',title);add(row,'b','',value).title=title==='SHA-256'?c.sha256:value}
          lane.setAttribute('aria-valuemax',c.frames-1);$('zoom').value=1;lane.style.width='100%';$('scroll').scrollLeft=0;redraw();
        }
        $('project').textContent=data.title;$('source').textContent=data.source;$('total').textContent=pad(data.cuts.length);
        data.cuts.forEach((cut,i)=>{const b=add($('cutList'),'button','cut'),img=add(b,'img');img.alt='';img.src=cut.folder+'/thumbnail.png';
          const t=add(b,'div','grow');add(t,'b','ellipsis',cut.name).title=cut.name;add(t,'div','num',ratio(cut)+'   ·   '+tc(cut.frames).slice(cut.frames>=108000?0:3));b.onclick=()=>{load(i);$('view').scrollIntoView({block:'nearest'})}});
        icon('prev','M5 5v14M19 5L8 12l11 7z');icon('back','M15 5l-7 7 7 7');icon('next','M9 5l7 7-7 7');
        icon('skip','M19 5v14M5 5l11 7-11 7z');icon('full','M4 9V4h5M15 4h5v5M4 15v5h5M15 20h5v-5');
        const playback=()=>{icon('play',movie.paused?'M7 4l13 8-13 8z':'M6 4h4v16H6zM14 4h4v16h-4z',true);
          icon('sound','M3 9h4l5-4v14l-5-4H3z'+(movie.muted?'M16 9l6 6M22 9l-6 6':'M16 9q3 3 0 6M19 6q6 6 0 12'))};
        $('play').onclick=movie.onclick=toggle;$('back').onclick=()=>seek(frame()-1);$('next').onclick=()=>seek(frame()+1);
        $('prev').onclick=()=>jump(-1);$('skip').onclick=()=>jump(1);$('sound').onclick=()=>{movie.muted=!movie.muted;playback()};
        if(movie.requestFullscreen){$('full').onclick=()=>movie.requestFullscreen()}else{$('full').style.display='none'}
        document.onfullscreenchange=()=>{movie.controls=!!document.fullscreenElement};
        let ticker=0,lastFrame=-1;
        function tick(){
          if(movie.paused)return;
          const f=frame();if(f!==lastFrame){lastFrame=f;refresh()}
          ticker=requestAnimationFrame(tick);
        }
        movie.onplay=()=>{playback();cancelAnimationFrame(ticker);lastFrame=-1;tick()};
        movie.onpause=movie.onended=()=>{cancelAnimationFrame(ticker);playback();refresh()};
        movie.ontimeupdate=movie.onseeked=refresh;
        movie.onerror=()=>{$('msg').textContent='Keep review.html beside the cut folders. Use Save MP4 for a local player.'};
        const scrub=e=>{const r=lane.getBoundingClientRect();seek((e.clientX-r.left)/r.width*c.frames)};
        lane.onpointerdown=e=>{lane.setPointerCapture(e.pointerId);scrubbing=true;scrub(e)};
        lane.onpointermove=e=>{if(scrubbing)scrub(e)};lane.onlostpointercapture=()=>{scrubbing=false};
        $('zoom').oninput=()=>{lane.style.width=$('zoom').value*100+'%';redraw();$('scroll').scrollLeft=frame()/c.frames*lane.clientWidth-$('scroll').clientWidth/2};
        document.onkeydown=e=>{
          if(outline.open||e.target.tagName==='INPUT'||e.metaKey||e.ctrlKey||e.altKey)return;
          if(e.key===' '&&e.target.tagName==='BUTTON')return;
          const map={' ':toggle,ArrowLeft:()=>seek(frame()-(e.shiftKey?30:1)),ArrowRight:()=>seek(frame()+(e.shiftKey?30:1)),'[':()=>jump(-1),']':()=>jump(1),Home:()=>seek(0),End:()=>seek(c.frames-1)};
          if(Object.hasOwn(map,e.key)){e.preventDefault();map[e.key]()}
        };
        new ResizeObserver(redraw).observe(lane);
        playback();load(0);
        </script></body></html>
        """#
    }
}

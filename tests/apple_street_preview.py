#!/usr/bin/env python3
"""Apple preview lifecycle tests using a stub SDK; no Apple quota is consumed."""
from pathlib import Path
from playwright.sync_api import sync_playwright
ROOT=Path(__file__).resolve().parent.parent
MODULE=(ROOT/'web/static/apple-street-preview.js').read_text()
FRAME=(ROOT/'web/static/apple-street-frame.html').read_text()
HTML='''<style>.tile{position:relative;width:300px;height:150px;margin:10px}.apple-street-preview{position:absolute;inset:0}[hidden]{display:none!important}</style>
<div id="tiles"></div><script>window.testCreated=0;window.testDestroyed=0;window.testLoading=0;window.testMaxLoading=0;</script><script src="/apple.js"></script>'''
SDK='''
class Preview extends EventTarget {
 constructor(host,coordinate,options){super();parent.testCreated++;parent.testLoading++;
 parent.testMaxLoading=Math.max(parent.testMaxLoading,parent.testLoading);
 this.element=document.createElement('div');this.element.textContent='Apple SDK test fixture';host.appendChild(this.element);
 this.openDialog=false;this.readyState='loading';this.pending=true;
 parent.testCoordinates?.push(coordinate.latitude);
 parent.testOptions=options;
 this.element.addEventListener('click',()=>{this.openDialog=true;this.dispatchEvent(new Event('enter-dialog'));});
 this.timer=setTimeout(()=>{this.pending=false;parent.testLoading--;this.readyState=coordinate.latitude<39?'error':'complete';this.dispatchEvent(new Event(this.readyState==='error'?'error':'load'));},coordinate.latitude===41?1000:30);}
 destroy(){clearTimeout(this.timer);if(this.pending){parent.testLoading--;this.pending=false;}parent.testDestroyed++;this.element.remove();this.readyState='destroyed';}
}
window.mapkit={LookAroundPreview:Preview,Coordinate:class{constructor(lat,lng){this.latitude=lat;this.longitude=lng;}}};
window[document.currentScript.dataset.callback]();'''
def main():
 with sync_playwright() as p:
  for name in ('chromium','webkit'):
   browser=getattr(p,name).launch()
   page=browser.new_page(viewport={'width':390,'height':844})
   errors=[];sdk_requests=[]
   page.on('pageerror',lambda e:errors.append(str(e)))
   def app(route):
    route.fulfill(content_type='application/javascript' if '/apple.js' in route.request.url else 'text/html',body=MODULE if '/apple.js' in route.request.url else FRAME if '/static/apple-street-frame.html' in route.request.url else HTML)
   page.route('http://localhost/**',app)
   def sdk(route):
    sdk_requests.append(True);route.fulfill(content_type='application/javascript',body=SDK)
   page.route('https://cdn.apple-mapkit.com/**',sdk)
   page.goto('http://localhost/?photos=apple')
   def render(lat=40,count=1):
    page.evaluate('''([lat,count])=>{const host=document.getElementById('tiles');host.innerHTML=Array.from({length:count},()=>'<div class="tile">'+AppleStreetPreview.html({lat,lng:-73,a:'Test address'})+'</div>').join('');AppleStreetPreview.watch(host);}''',[lat,count])
   render()
   page.get_by_text('Connect Apple Maps to preview photos',exact=True).wait_for()
   assert not sdk_requests
   page.evaluate("sessionStorage.setItem('fac.apple_maps_token','test.web.token')")
   page.reload();render(count=4)
   page.wait_for_function('parent.testCreated===4 && parent.testLoading===0')
   assert len(sdk_requests)==4
   # 5 since 2026-09-15: three at a time left visible cards queued behind each
   # other, and Safari never finishes an off-screen preview, so the slot that
   # used to warm the next row jammed the queue for 45 s.
   assert page.evaluate('parent.testMaxLoading')<=5
   assert page.locator('.apple-street-status:not([hidden])').count()==0
   assert page.evaluate('parent.testOptions.isNavigationEnabled && parent.testOptions.isScrollEnabled && parent.testOptions.isZoomEnabled')
   attrs=page.locator('iframe').first.content_frame.locator('script[data-libraries]').evaluate('(el)=>({libraries:el.dataset.libraries,token:el.dataset.token})')
   assert attrs=={'libraries':'look-around','token':'test.web.token'}
   first_frame=page.locator('iframe').first
   first_frame.content_frame.get_by_text('Apple SDK test fixture').click()
   page.wait_for_function('document.querySelector("iframe").matches(":popover-open")')
   assert first_frame.evaluate('(f)=>f.clientWidth')==390
   page.evaluate('AppleStreetPreview.close(document.getElementById("tiles"))')
   page.wait_for_function('!document.querySelector("iframe").hasAttribute("popover")')
   assert page.locator('iframe').count()==4, 'Closing the viewer should keep its iframe available for deferred cleanup'
   first_frame.content_frame.get_by_text('Apple SDK test fixture').click()
   page.wait_for_function('document.querySelector("iframe").matches(":popover-open")')
   page.keyboard.press('Escape')
   page.wait_for_function('!document.querySelector("iframe").hasAttribute("popover")')
   assert first_frame.evaluate('(f)=>f.clientWidth')==300
   render(38)
   page.get_by_text('Apple street imagery is unavailable here',exact=True).wait_for()
   assert page.locator('iframe').count()==0
   page.evaluate("document.getElementById('tiles').style.marginTop='2000px'")
   before=page.evaluate('parent.testCreated');render(40)
   page.wait_for_timeout(100)
   assert page.evaluate('parent.testCreated')==before
   page.locator('.tile').scroll_into_view_if_needed()
   page.wait_for_function('parent.testLoading===0 && document.querySelector(".apple-street-status").hidden')
   assert page.evaluate('parent.testCreated')==before+1
   # Warm the next row inside the actual scrolling grid; do not warm distant rows.
   page.reload()
   page.evaluate("""()=>{window.testCoordinates=[];const host=document.getElementById('tiles');
    host.innerHTML='<div id="grid" style="height:170px;overflow:auto"></div>';
    const grid=document.getElementById('grid');grid.innerHTML=Array.from({length:10},(_,i)=>'<div class="tile">'+AppleStreetPreview.html({lat:40+i/100,lng:-73})+'</div>').join('');AppleStreetPreview.watch(grid);}""")
   page.wait_for_function('window.testCoordinates.length>=3 && window.testLoading===0')
   assert page.evaluate('window.testCoordinates[0]')==40
   assert page.evaluate('window.testCoordinates.length')<=4
   assert page.evaluate('window.testMaxLoading')<=3
   warmed=page.evaluate('window.testCreated')
   page.evaluate("document.getElementById('grid').scrollTop=160")
   page.locator('#grid .tile').nth(1).locator('.apple-street-status[hidden]').wait_for(state='attached')
   # A slow photo left far behind is cancelled so it cannot block a new row.
   page.reload()
   page.evaluate("""()=>{window.testCoordinates=[];const host=document.getElementById('tiles');
    host.innerHTML='<div id="grid" style="height:150px;overflow:auto"></div>';
    const grid=document.getElementById('grid');grid.innerHTML=Array.from({length:14},(_,i)=>'<div class="tile">'+AppleStreetPreview.html({lat:i===0?41:42+i/100,lng:-73})+'</div>').join('');AppleStreetPreview.watch(grid);}""")
   page.wait_for_function('window.testCoordinates.includes(41)')
   page.evaluate("document.getElementById('grid').scrollTop=1600")
   page.wait_for_function("!document.querySelector('[data-apple-lat=\"41\"] iframe')")
   page.wait_for_function('window.testCoordinates.some(lat=>lat>=42.09)')
   # A photo flapping in and out of view mid-load is parked after four mounts
   # in 10 s instead of remounting forever (2026-10-13: an iPhone died after
   # 19 mounts of one photo in 12 s). lat 41 loads slowly, so every hide
   # lands mid-load and tears the preview down.
   page.reload()
   page.evaluate("""()=>{window.steps=[];window.facTrace=s=>steps.push(s);const host=document.getElementById('tiles');
    host.innerHTML='<div class="tile" id="flap">'+AppleStreetPreview.html({lat:41,lng:-73})+'</div>';AppleStreetPreview.watch(host);}""")
   for _ in range(10):
    page.wait_for_timeout(150);page.evaluate("document.getElementById('flap').style.display='none'")
    page.wait_for_timeout(150);page.evaluate("document.getElementById('flap').style.display=''")
   page.wait_for_timeout(300)
   mounts=page.evaluate("steps.filter(s=>s.startsWith('la:mount')).length")
   assert mounts<=4, f'a flapping photo should stop at 4 mounts, got {mounts}: {page.evaluate("steps")}'
   assert page.evaluate("steps.some(s=>s.startsWith('la:park'))"), page.evaluate('steps')
   # A list that keeps rebuilding starts no previews until it holds still
   # (2026-11-19: a Mac Safari page started four 10 ms after boot's first
   # build and threw them away 250 ms later when the feeds rebuilt the list).
   grid_js='''([lats])=>{const host=document.getElementById('tiles');let grid=document.getElementById('grid');
    if(!grid){host.innerHTML='<div id="grid" style="height:400px;overflow:auto"></div>';grid=document.getElementById('grid');}
    grid.innerHTML=lats.map(lat=>'<div class="tile">'+AppleStreetPreview.html({lat,lng:-73})+'</div>').join('');AppleStreetPreview.watch(grid);}'''
   page.reload()
   page.evaluate("()=>{window.steps=[];window.facTrace=s=>steps.push(s);}")
   for _ in range(6):
    page.evaluate(grid_js,[[40.5,40.51]]);page.wait_for_timeout(150)
   assert page.evaluate('parent.testCreated')==0, f'previews started while the list was still rebuilding: {page.evaluate("steps")}'
   page.wait_for_function('parent.testCreated===2 && parent.testLoading===0')
   # The same building rebuilt into a new tile again and again is one photo
   # remounting: parked after four mounts in 10 s, like a flapping tile
   # (2026-11-17: a Mac page rebuilt the same eleven cards every ~1.3 s).
   page.reload()
   page.evaluate("()=>{window.steps=[];window.facTrace=s=>steps.push(s);}")
   for _ in range(6):
    page.evaluate(grid_js,[[40.7]]);page.wait_for_timeout(800)
   mounts=page.evaluate("steps.filter(s=>s.startsWith('la:mount')).length")
   assert mounts<=4, f'one building rebuilt six times should stop at 4 mounts, got {mounts}: {page.evaluate("steps")}'
   assert page.evaluate("steps.some(s=>s.startsWith('la:park'))"), page.evaluate('steps')
   # Default local and production pages use Apple; Mapillary stays opt-in locally.
   page.goto('http://localhost/')
   assert page.evaluate('AppleStreetPreview.enabled')
   page.goto('http://localhost/?photos=mapillary')
   assert not page.evaluate('AppleStreetPreview.enabled')
   # Counted only now, after two navigations have torn down the grid above:
   # an SDK request its last frames had already started could still reach the
   # route handler after the old baseline was taken, and under a loaded Mac
   # (2026-09-27, load ~150) that failed this assert on an unchanged tree.
   before_requests=len(sdk_requests)
   page.route('https://findacrib.com/**',app)
   page.goto('https://findacrib.com/')
   assert page.evaluate('AppleStreetPreview.enabled')
   render()
   page.get_by_text('Street photo temporarily unavailable',exact=True).wait_for()
   assert not page.locator('a[href="/apple-preview/"]').count()
   assert len(sdk_requests)==before_requests
   page.add_init_script("window.APPLE_MAPS_TOKEN='test.web.token'")
   page.reload();render()
   page.wait_for_function('document.querySelector(".apple-street-status").hidden')
   assert page.locator('iframe').count()==1
   page.evaluate('AppleStreetPreview.release(document.getElementById("tiles"))')
   assert page.locator('iframe').count()==0
   page.route('https://unrelated.example/**',app)
   page.goto('https://unrelated.example/')
   assert not page.evaluate('AppleStreetPreview.enabled')
   assert not errors, errors
   # A phone that churns through DIFFERENT photos (2026-10-23: five previews
   # in 3.3 s, a fresh WebGL document each, and the page died) starts at
   # most three in ten seconds, whichever photos they are.
   phone=browser.new_context(viewport={'width':390,'height':844},has_touch=True,is_mobile=True) if name=='chromium' else None
   if phone:
    tp=phone.new_page();tp.route('http://localhost/**',app);tp.route('https://cdn.apple-mapkit.com/**',sdk)
    tp.add_init_script("window.APPLE_MAPS_TOKEN='test.web.token'")
    tp.goto('http://localhost/?photos=apple')
    tp.evaluate("()=>{window.steps=[];window.facTrace=s=>steps.push(s);}")
    for i in range(5):
     tp.evaluate("""(i)=>{const host=document.getElementById('tiles');host.innerHTML=[0,1].map(k=>'<div class="tile">'+AppleStreetPreview.html({lat:40+(i*2+k)/100,lng:-73,a:'Churn'})+'</div>').join('');AppleStreetPreview.watch(host);}""",i)
     tp.wait_for_timeout(250)
    mounts=tp.evaluate("steps.filter(s=>s.startsWith('la:mount')).length")
    assert mounts<=2, f'a phone should start at most 2 previews in 15 s (2026-11-30), got {mounts}: {tp.evaluate("steps")}'
    assert tp.evaluate("steps.some(s=>s.startsWith('la:budget'))"), tp.evaluate('steps')
    # A phone does not start a preview while the list is moving (2026-12-07:
    # one iPhone's page died three times in six minutes, each time as a
    # preview started mid-scroll). The card is on screen the whole time.
    def phone_page():
     t=phone.new_page();t.route('http://localhost/**',app);t.route('https://cdn.apple-mapkit.com/**',sdk)
     t.add_init_script("window.APPLE_MAPS_TOKEN='test.web.token'")
     t.goto('http://localhost/?photos=apple')
     t.evaluate("()=>{window.steps=[];window.facTrace=s=>steps.push([Date.now(),s]);}")
     return t
    ts=phone_page()
    ts.evaluate("""()=>{document.body.insertAdjacentHTML('beforeend','<div id="grid" style="height:400px;overflow:auto"><div class="tile">'+AppleStreetPreview.html({lat:40.5,lng:-73,a:'Moving list'})+'</div><div style="height:3000px"></div></div>');
      const grid=document.getElementById('grid');window.moving=setInterval(()=>{grid.scrollTop=(grid.scrollTop+2)%40;},100);AppleStreetPreview.watch(grid);}""")
    ts.wait_for_timeout(1300)
    assert not ts.evaluate("steps.some(s=>s[1].startsWith('la:mount'))"), f'a preview started while the list was scrolling: {ts.evaluate("steps")}'
    ts.evaluate("clearInterval(window.moving)")
    ts.wait_for_function("steps.some(s=>s[1].startsWith('la:mount'))",timeout=3000)
    ts.close()
    # ...and not straight after one was torn down half-built: the two deaths
    # came 3-4 ms after such a teardown. The next start waits 1.5 s.
    tc=phone_page()
    tc.evaluate("""()=>{const host=document.getElementById('tiles');host.innerHTML='<div class="tile">'+AppleStreetPreview.html({lat:41,lng:-73,a:'Slow one'})+'</div>';AppleStreetPreview.watch(host);}""")
    tc.wait_for_function("steps.some(s=>s[1].startsWith('la:mount')) && document.querySelector('iframe')")
    tc.wait_for_timeout(150)
    torn=tc.evaluate("""()=>{const host=document.getElementById('tiles');host.innerHTML='<div class="tile">'+AppleStreetPreview.html({lat:40.77,lng:-73,a:'Next one'})+'</div>';AppleStreetPreview.watch(host);return Date.now();}""")
    tc.wait_for_function("steps.filter(s=>s[1].startsWith('la:mount')).length===2",timeout=5000)
    second=tc.evaluate("steps.filter(s=>s[1].startsWith('la:mount'))[1][0]")
    assert second-torn>=1400, f'the next preview started {second-torn} ms after a mid-load teardown: {tc.evaluate("steps")}'
    assert tc.evaluate("steps.some(s=>s[1].startsWith('la:cool'))"), tc.evaluate('steps')
    tc.close()
    phone.close()
   print(f'PASS {name}: token setup, isolated frames, lazy initialization, concurrency, settle + per-building remounts, cleanup, coverage errors, hostname gating{", phone mount budget, still list, pause after a teardown" if phone else ""}',flush=True)
   browser.close()
if __name__=='__main__':main()

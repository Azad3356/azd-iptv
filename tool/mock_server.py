# Sahte Xtream paneli. Bilerek tutarsiz tipler, bozuk kanallar ve gercek panel davranislari icerir.
import base64, io, json, os, re, sys, threading, time
from datetime import datetime, timedelta, timezone
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from urllib.parse import urlparse, parse_qs
from PIL import Image, ImageDraw, ImageFont
D=os.path.dirname(os.path.abspath(__file__))+'/media'; PORT=int(sys.argv[1]); LOG=open(sys.argv[2],'a',buffering=1); FONT=sys.argv[3]
TZ=timezone(timedelta(hours=1)); U,P='azad','gizli1'   # sunucu saati UTC+1: istemci bunu kendisi bulmali
b=lambda s: base64.b64encode(s.encode()).decode()
CH=[(101,'TRT 1 HD','1'),(102,'Kanal D HD','1'),(103,'Show TV','1'),(104,'ATV HD','1'),(105,'NTV (yalnız HLS)','2'),(106,'Haber (kopan yayın)','2'),(107,'CNN Türk','2'),(108,'Kapalı Kanal','2'),(109,'Spor 1','3'),(110,'Spor 2','3'),(111,'Yetişkin 1','9')]+[(200+i,f'Yöresel {i}','4') for i in range(400)]
MV=[(501,'Şampiyon','20'),(502,'Dağ','20'),(503,'Ayla','21'),(504,'Çiğdem ve Işık','21')]+[(600+i,f'Arşiv Filmi {i}','22') for i in range(300)]
SR=[(701,'Kuruluş','30'),(702,'Gönül Dağı','30'),(703,'Boş Dizi','31')]
def cats(l): return [{'category_id':a,'category_name':n,'parent_id':0} for a,n in l]
def epg(sid,full):
    n=datetime.now(timezone.utc).replace(minute=0,second=0,microsecond=0); out=[]
    names=['Sabah Haberleri','Belgesel: Anadolu','Yemek Zamanı','Öğle Bülteni','Dizi Tekrarı','Ana Haber','Büyük Maç','Gece Filmi']
    for h in range(-50 if full else 0, 26 if full else 5):
        a=n+timedelta(hours=h); z=a+timedelta(hours=1)
        out.append({'id':str(h),'title':b(names[(h+sid)%8]),'description':b('Örnek açıklama: şehir, göl, ırmak.'),'start':a.astimezone(TZ).strftime('%Y-%m-%d %H:%M:%S'),'end':z.astimezone(TZ).strftime('%Y-%m-%d %H:%M:%S'),'start_timestamp':str(int(a.timestamp())),'stop_timestamp':int(z.timestamp()),'has_archive':1 if h<0 else 0})
    return {'epg_listings':out}
_img={}
def img(t,w,h):
    if (t,w) not in _img:
        c=sum(map(ord,t)); im=Image.new('RGB',(w,h),((c*37)%110+40,(c*53)%110+40,(c*91)%110+50)); d=ImageDraw.Draw(im); f=ImageFont.truetype(FONT,w//9); d.multiline_text((w//2,h//2),t.replace(' ','\n'),font=f,fill='white',anchor='mm',align='center'); o=io.BytesIO(); im.save(o,'PNG'); _img[(t,w)]=o.getvalue()
    return _img[(t,w)]
OPEN=0; LK=threading.Lock()
class H(BaseHTTPRequestHandler):
    tek=False
    protocol_version='HTTP/1.1'
    def log_message(self,*a): pass
    def send(self,body,ct='application/json',code=200,extra={}):
        if not isinstance(body,bytes): body=json.dumps(body,ensure_ascii=False).encode()
        self.send_response(code); self.send_header('Content-Type',ct); self.send_header('Content-Length',str(len(body)))
        for k,v in extra.items(): self.send_header(k,v)
        self.end_headers(); self.wfile.write(body)
    def file(self,p,ct):
        d=open(p,'rb').read(); r=re.match(r'bytes=(\d+)-(\d*)',self.headers.get('Range',''))
        if r: a=int(r[1]); z=int(r[2] or len(d)-1); return self.send(d[a:z+1],ct,206,{'Content-Range':f'bytes {a}-{z}/{len(d)}','Accept-Ranges':'bytes'})
        self.send(d,ct,200,{'Accept-Ranges':'bytes'})
    def stream(self,drop=None):
        global OPEN
        with LK: OPEN+=1; n=OPEN; LOG.write(f'ACIK {n}\n')
        try:
            if self.tek and n>1: return self.send(b'',code=403)
            self._stream(drop)
        finally:
            with LK: OPEN-=1
    def slow(self,p,ct):
        d=open(p,'rb').read(); r=re.match(r'bytes=(\d+)-(\d*)',self.headers.get('Range','')); a=int(r[1]) if r else 0; z=int(r[2] or len(d)-1) if r else len(d)-1
        self.send_response(206 if r else 200); self.send_header('Content-Type',ct); self.send_header('Accept-Ranges','bytes'); self.send_header('ETag','"x1"'); self.send_header('Content-Length',str(z-a+1))
        if r: self.send_header('Content-Range',f'bytes {a}-{z}/{len(d)}')
        self.end_headers(); step=max(1,len(d)//60)
        for i in range(a,z+1,step): self.wfile.write(d[i:min(i+step,z+1)]); time.sleep(.25)
    def do_POST(self):
        n=int(self.headers.get('Content-Length',0)); LOG.write(f"POST {self.path} {n}\n")
        while n>0: n-=len(self.rfile.read(min(n,65536)))
        self.send(b'')
    def _stream(self,drop=None):
        self.send_response(200); self.send_header('Content-Type','video/mp2t'); self.send_header('Connection','close'); self.end_headers(); self.close_connection=True
        d=open(D+'/live.ts','rb').read(); rate=len(d)/40; t0=time.time(); sent=0
        while True:
            el=time.time()-t0
            if drop and el>drop: return
            want=int((el+3)*rate)
            while sent<want: k=sent%len(d); c=d[k:k+18800]; self.wfile.write(c); sent+=len(c)
            time.sleep(.05)
    def do_GET(self):
        u=urlparse(self.path); q={k:v[0] for k,v in parse_qs(u.query).items()}; path=u.path
        LOG.write(f"{time.time():.1f} {self.path} UA={self.headers.get('User-Agent')} RANGE={self.headers.get('Range')}\n")
        try: self.route(path,q)
        except (BrokenPipeError,ConnectionResetError): pass
    def route(self,path,q):
        base=f"http://{self.headers.get('Host') or f'127.0.0.1:{PORT}'}"
        if path=='/__down':
            n=int(q.get('bytes',0)); self.send_response(200); self.send_header('Content-Length',str(n)); self.end_headers(); b=bytes(65536)
            while n>0: self.wfile.write(b[:n]); n-=65536
            return
        U='azad'
        if '/tek/' in path or q.get('username')=='tek': U='tek'; self.tek=True
        if path.startswith('/img/'): _,_,k,t=path.split('/',3); from_=__import__('urllib.parse',fromlist=['unquote']).unquote(t)[:-4]; return self.send(img(from_,*((200,300) if k=='p' else (200,140))),'image/png')
        if path=='/player_api.php':
            if (q.get('username'),q.get('password'))!=(U,P): return self.send({'user_info':{'auth':0}})
            a=q.get('action'); n=datetime.now(timezone.utc)
            if not a: return self.send({'user_info':{'username':U,'auth':1,'status':'Active','exp_date':str(int((n+timedelta(days=43)).timestamp())),'max_connections':'1' if self.tek else '2','active_cons':0},'server_info':{'timezone':'Europe/Paris','timestamp_now':int(n.timestamp()),'time_now':n.astimezone(TZ).strftime('%Y-%m-%d %H:%M:%S')}})
            if a=='get_live_categories': return self.send(cats([('1','Ulusal'),('2','Haber'),('3','Spor'),('4','Yöresel'),('9','Yetişkin')]))
            if a=='get_live_streams': return self.send([{'num':i+1,'name':m,'stream_id':s if i%2 else str(s),'stream_icon':f'{base}/img/l/{m}.png' if i<11 else None,'epg_channel_id':f'c{s}','category_id':c,'tv_archive':1 if s==101 else 0,'tv_archive_duration':'2' if s==101 else 0} for i,(s,m,c) in enumerate(CH)])
            if a=='get_vod_categories': return self.send(cats([('20','Yerli Sinema'),('21','Dram'),('22','Arşiv')]))
            if a=='get_vod_streams': return self.send([{'num':i,'name':m,'stream_id':s,'stream_icon':f'{base}/img/p/{m}.png','rating':'8.1' if i%2 else 7,'added':str(1700000000+(4 if i<4 else 0)*1000+i),'category_id':c,'container_extension':'mkv'} for i,(s,m,c) in enumerate(MV)])
            if a=='get_series_categories': return self.send(cats([('30','Yerli Diziler'),('31','Diğer')]))
            if a=='get_series': return self.send([{'num':i,'name':m,'series_id':s,'cover':f'{base}/img/p/{m}.png','plot':'Örnek dizi özeti.','genre':'Dram','releaseDate':'2024-01-01','rating':'8','category_id':c} for i,(s,m,c) in enumerate(SR)])
            if a=='get_series_info':
                if q['series_id']=='703': return self.send({'info':{},'episodes':[]})
                return self.send({'info':{'plot':'x'},'episodes':{str(k):[{'id':f'{q["series_id"]}{k}{n}','episode_num':n,'title':f'Bölüm {n}','container_extension':'mp4','season':k,'info':{'duration_secs':45,'movie_image':f'{base}/img/l/S{k}B{n}.png'}} for n in (2,1,3)] for k in (1,2)}})
            if a=='get_vod_info': return self.send({'info':{'plot':'Gerçek bir hikâyeden uyarlanan örnek film özeti.','cast':'Oyuncu A, Oyuncu B','director':'Yönetmen C','genre':'Dram','releasedate':'2018','duration':'01:30:00','rating':'8.1'},'movie_data':{}})
            if a in('get_short_epg','get_simple_data_table'): return self.send(epg(int(q['stream_id']),a!='get_short_epg'))
            return self.send([])
        if path=='/get.php' or path=='/liste.m3u':
            L=['#EXTM3U url-tvg="%s/epg.xml"'%base]+[f'#EXTINF:-1 tvg-id="c{s}" tvg-logo="{base}/img/l/{m}.png" group-title="Liste",{m}\n{base}/live/{U}/{P}/{s}.ts' for s,m,c in CH[:6]]+[f'#EXTINF:-1 group-title="Dizi",Deneme S01E0{n}\n{base}/series/{U}/{P}/70111.mp4' for n in(1,2)]
            return self.send('\n'.join(L).encode(),'audio/x-mpegurl')
        if path=='/epg.xml':
            x='<tv>'+''.join(f'<programme start="{(datetime.fromtimestamp(int(e["start_timestamp"]),TZ)).strftime("%Y%m%d%H%M%S %z")}" stop="{(datetime.fromtimestamp(e["stop_timestamp"],TZ)).strftime("%Y%m%d%H%M%S %z")}" channel="c101"><title>XMLTV {base64.b64decode(e["title"]).decode()}</title></programme>' for e in epg(101,True)['epg_listings'])+'</tv>'; return self.send(x.encode(),'text/xml')
        m=re.match(rf'/(live|movie|series)/{U}/{P}/(\d+)\.(\w+)$',path)
        if m:
            k,i,e=m[1],int(m[2]),m[3]
            if k=='movie' and i==502: return self.slow(D+'/movie.mkv','video/x-matroska')
            if k=='movie': return self.file(D+'/movie.mkv','video/x-matroska')
            if k=='series': return self.file(D+'/ep.mp4','video/mp4')
            if i==108 or (i==105 and e=='ts'): return self.send(b'',code=404)
            if e=='m3u8': return self.send(open(D+'/hls/i.m3u8').read().replace('i','/hls/i').replace('/hls/i','/hls/i').encode() if False else re.sub(r'(?m)^(i\d+\.ts)',r'/hls/\1',open(D+'/hls/i.m3u8').read()).encode(),'application/vnd.apple.mpegurl')
            return self.stream(drop=6 if i==106 else None)
        m=re.match(r'/hls/(i\d+\.ts)$',path)
        if m: return self.file(D+'/hls/'+m[1],'video/mp2t')
        if path.startswith(f'/timeshift/{U}/{P}/'): return self.file(D+'/live.ts','video/mp2t')
        self.send(b'',code=404)
ThreadingHTTPServer(('0.0.0.0',PORT),H).serve_forever()

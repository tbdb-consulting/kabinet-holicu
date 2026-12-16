/* Majitel → Simulace rozpisu (Keksa 5. 12. 2026): z hodin, kdy holič chce a může, na konkrétní rezervace 3, 4 a 5 h.
   Vstupy se při každém otevření načtou živě z databáze (public.app_simulace_vstupy, jen admin a majitel):
   rozhodnutí o nájmu (hodiny týdně, křesla, fixní bloky), poslední odpověď z dotazníku po hodinách (2. verze),
   a dokud ji holič nemá, údaje z 1. dotazníku (kdy nemůže, hodin v kuse) a rezervace střihu z Reservanta jako přednost hodin.
   Postup schválený 4. 12. 2026 (Otázky\261204_algoritmus_smeny_z_hodin_pripominky.html): fixní bloky napřed, pak kola po jedné
   rezervaci (první holič s vyšší osobní předností, pak ten, kdo má splněno nejméně), rezervace nesmí na křesle nechat mezeru kratší než 3 h, opravné kolo, návrhy řešení.
   Nic neukládá. Používá globální SB, SB_URL, SB_KEY, nactiSkript(), esc() z index.html. */
const SM={stav:'',V:null,R:null,par:'S',chyba:''};
const SM_DK=['Po','Ut','St','Ct','Pa','So','Ne'],SM_DN=['Po','Út','St','Čt','Pá','So','Ne'],SM_H0=8,SM_H1=20,SM_NH=12;

// výpočet – čistá funkce (dá se pustit i mimo prohlížeč)
function smSpocti(V,par){
  // víkend (So, Ne) se plánuje jen na křeslech provozovny, která ho má zapnutý (analytika.provozovna.vikend); bez takového křesla zůstává týden Po–Pá
  const KR=(V.kresla||[]).map(([kod,nazev,prov,vik])=>({kod,nazev,prov,vik:!!vik}));
  const ND=KR.some(k=>k.vik)?7:5,DK=SM_DK.slice(0,ND),DN=SM_DN,H0=SM_H0,H1=SM_H1,NH=SM_NH,zav=(ci,d)=>d>4&&!KR[ci].vik;
  const obs=KR.map(()=>DK.map(()=>Array(NH).fill(null)));
  const fixy=[];
  // fixní bloky obsadí křesla jako první
  V.holici.forEach(o=>{const bl=[];(o.kresla||[]).forEach(k=>{const ci=KR.findIndex(q=>q.kod===k.kod);
      (k.okno||[]).forEach(([d,a,b])=>{bl.push([d,a,b,k.kod]);if(ci>=0&&d>=0&&d<ND)for(let h=Math.max(a,H0);h<Math.min(b,H1);h++)obs[ci][d][h-H0]='#'+o.jmeno})});
    o._okna=bl;if(bl.length)fixy.push({j:o.jmeno,h:+o.hodin_tyden||0,hs:+o.hodin_smeny_tyden||0,bl})});
  const bezNm=[];
  // volné hodiny, cíl hodin, přednost hodin
  const U=V.holici.map(o=>{const cil=o.zpusob==='smeny'?+o.hodin_tyden:(+o.hodin_smeny_tyden||0);if(!(cil>0))return null;
    const okno=(d,h)=>o._okna.some(([dd,a,b])=>dd===d&&a<=h&&h<b);
    const v2=o.v2&&o.v2.data,v1=o.v1,pozn=[];let free,w,dl,p0=4,pref=[],zdroj;
    if(v2){zdroj='v2';
      const hh=v2.hodiny||{},stri=!!hh.sudy,g=stri?(par==='L'?hh.lichy:hh.sudy)||{}:hh.kazdy||{};
      dl=DK.map(k=>{const q=(v2.delka||{})[k];return q&&q.max>=3?[Math.max(3,q.min||3),q.max]:null});
      free=DK.map((k,d)=>Array.from({length:NH},(_,i)=>!!dl[d]&&!((g[k]||{}).nemuzu||[]).includes(i+H0)&&!okno(d,i+H0)));
      w=DK.map(k=>Array.from({length:NH},(_,i)=>((g[k]||{}).urcite||[]).includes(i+H0)?1:((g[k]||{}).spise||[]).includes(i+H0)?.6:.1));
      p0=v2.dny==='min'?5:v2.dny==='vic'?3:4;pref=Array.isArray(v2.kresla)?v2.kresla:[];
      if(stri)pozn.push('má jiný sudý a lichý týden – počítá se '+(par==='L'?'lichý':'sudý'));
      if(v2.hodin_tyden!=null&&+v2.hodin_tyden!==cil)pozn.push(`v dotazníku chce ${+v2.hodin_tyden} h týdně, v rozhodnutí o nájmu má ${cil} h`);
      if(v2.fix&&v2.fix.zmenen)pozn.push('navrhuje změnu fixu: '+(v2.fix.bloky||''));
    }else{
      const mx=Math.max(1,...(o.rez||[]).map(r=>+r[2]||0)),rz=DK.map(()=>Array(NH).fill(0));
      (o.rez||[]).forEach(([d,h,x])=>{if(d>=0&&d<ND&&h>=H0&&h<H1)rz[d][h-H0]=(+x||0)/mx});w=rz;
      if(v1){zdroj='v1';
        dl=DK.map(k=>{const q=(v1.delka||{})[k];return q&&q.max>0?[+q.min||0,+q.max]:null});
        free=DK.map((k,d)=>Array.from({length:NH},(_,i)=>!!dl[d]&&!((v1.nemuzu||{})[k]||[]).includes(i+H0)&&!okno(d,i+H0)));
        p0=(v1.poradi||[])[0]||4;
        if(!v1.nemuzu){bezNm.push(o.jmeno);pozn.push('v 1. dotazníku nevyplnil(a), kdy nemůže – počítá se, že může kdykoli Po–Pá 8–20')}
      }else{zdroj='nic';dl=DK.map((k,d)=>d<5?[3,10]:null);free=DK.map((k,d)=>Array.from({length:NH},(_,i)=>!okno(d,i+H0)));
        pozn.push('nevyplnil(a) žádný dotazník – počítá se, že může kdykoli Po–Pá 8–20')}
    }
    const pl=p0===6?6:p0,ps=p0===6?3:p0;   // 6 h = dvě 3h rezervace za sebou
    return {j:o.jmeno,pr:+o.prednost||0,prov:o.provozovna||'OBE',cil,free,w,pl,ps,dl,okna:o._okna.length?o._okna:null,vlastni:(o.kresla||[]).map(k=>k.kod),pref,zdroj,kdy:(o.v2||o.v1||{}).kdy||null,dost:0,dny:new Set(),bl:[],pozn}}).filter(Boolean);
  const provOk=(x,k)=>x.prov==='OBE'||x.prov===k.prov;
  // pořadí křesel: vlastní křeslo, pak pořadí z nového dotazníku, pak podle volného místa v hodinách, kdy holič může a chce
  U.forEach(x=>{const sk=KR.map((k,ci)=>{if(!provOk(x,k)&&!x.vlastni.includes(k.kod)&&!x.pref.includes(k.kod))return null;let s=0;
      for(let d=0;d<ND;d++)if(!zav(ci,d))for(let i=0;i<NH;i++)if(x.free[d][i]&&!obs[ci][d][i])s+=.2+x.w[d][i];
      const pi=x.pref.indexOf(k.kod);
      return {ci,s:s+(x.vlastni.includes(k.kod)?1e6:0)+(pi>=0?1e4*(x.pref.length-pi):0)}}).filter(Boolean).sort((a,b)=>b.s-a.s||a.ci-b.ci);
    x.kres=sk.map(q=>q.ci)});
  // rozklad délky dne na rezervace 3, 4 a 5 h
  function split(L,p){let best=null;for(let c5=0;c5*5<=L;c5++)for(let c4=0;c5*5+c4*4<=L;c4++){const z=L-c5*5-c4*4;if(z%3)continue;const c3=z/3,c={3:c3,4:c4,5:c5};
      const s=(c[p]||0)*10-(c3+c4+c5);if(!best||s>best.s)best={s,v:[...Array(c5).fill(5),...Array(c4).fill(4),...Array(c3).fill(3)]}}
    return best&&best.v}
  const volno=(ci,d,a,b)=>{for(let h=a;h<b;h++)if(obs[ci][d][h-H0])return false;return true};
  // rezervace nesmí na křesle nechat mezeru kratší než 3 h
  function mezery(ci,d,a,b){let ra=a,rb=b;while(ra>H0&&!obs[ci][d][ra-1-H0])ra--;while(rb<H1&&!obs[ci][d][rb-H0])rb++;const l=a-ra,r=rb-b;return (l===0||l>=3)&&(r===0||r>=3)}
  // zbytek hodin musí jít rozložit do zbylých dnů v mezích nejkratší a nejdelší doby v kuse
  function jde(x,r,bezDne){if(r===0)return true;const dny=DK.map((_,d)=>d).filter(d=>d!==bezDne&&!x.dny.has(d)&&x.dl[d]&&x.free[d].filter(Boolean).length>=3);if(!dny.length)return false;
    const gmin=Math.max(3,Math.min(...dny.map(d=>x.dl[d][0]))),gmax=Math.max(3,...dny.map(d=>Math.min(x.dl[d][1],10)));for(let n=1;n<=dny.length;n++)if(n*gmin<=r&&r<=n*gmax)return true;return false}
  function kandidati(x,opt={}){const zb=x.cil-x.dost,v=[];if(zb<3)return v;
    x.kres.forEach((ci,rank)=>{for(let d=0;d<ND;d++){if(x.dny.has(d)||!x.dl[d]||zav(ci,d))continue;const [dmin,dmax]=x.dl[d];
      for(let a=H0;a<=H1-3;a++)for(let L=3;L<=10&&a+L<=H1;L++){const b=a+L;
        if(L>Math.max(dmax,3)||L>zb||(zb-L>0&&zb-L<3))continue;
        let ok=true,ws=0;for(let h=a;h<b;h++){if(!x.free[d][h-H0]){ok=false;break}ws+=x.w[d][h-H0]}if(!ok)break;
        if(!split(L,x.ps)||!volno(ci,d,a,b)||!mezery(ci,d,a,b))continue;
        const kratsi=L<dmin;if(kratsi&&!opt.relax&&zb>=dmin)continue;
        // u holiče s fixem jen rezervace hned vedle fixního bloku na stejném křesle, jinak s velkou srážkou
        let uOkna=0;if(x.okna){const m=x.okna.find(([dd,oa,ob,kod])=>dd===d&&(ob===a||oa===b)&&kod===KR[ci].kod);uOkna=m?6:-6}
        const tgt=Math.min(Math.max(dmin,Math.min(dmax,x.pl)),zb);
        const s=ws/L*10-Math.abs(L-tgt)*2-(kratsi?8:0)+(x.kres.length-rank)/x.kres.length*3+(x.bl.some(m=>m.ci===ci)?3:0)+uOkna+(jde(x,zb-L,d)?20:0);
        v.push({s,ci,d,a,b,L,kratsi})}}});
    return v.sort((p,q)=>q.s-p.s)}
  function poloz(x,c){for(let h=c.a;h<c.b;h++)obs[c.ci][c.d][h-H0]=x.j;x.dost+=c.L;x.dny.add(c.d);x.bl.push(c)}
  function zvedni(x,c){for(let h=c.a;h<c.b;h++)obs[c.ci][c.d][h-H0]=null;x.dost-=c.L;x.dny.delete(c.d);x.bl.splice(x.bl.indexOf(c),1)}
  const volnychH=x=>x.free.reduce((s,r,d)=>s+(x.dl[d]?r.filter(Boolean).length:0),0);
  // kola po jedné rezervaci; první holič s vyšší osobní předností (0–3 od Toma, K5), pak ten, kdo má splněno nejméně, při shodě ten s nejméně volnými hodinami
  for(let kolo=0;kolo<30;kolo++){let nekdo=false;
    const por=U.filter(x=>x.dost<x.cil).sort((a,b)=>b.pr-a.pr||a.dost/a.cil-b.dost/b.cil||volnychH(a)/a.cil-volnychH(b)/b.cil||a.j.localeCompare(b.j,'cs'));
    for(const x of por){const k=kandidati(x)[0];if(k){poloz(x,k);nekdo=true}}
    if(!nekdo)break}
  // opravné kolo – kratší rezervace, prodloužení dne, posun rezervace jiného holiče
  const opravy=[];
  for(let it=0;it<20;it++){let zmena=false;
    for(const x of U.filter(u=>u.dost<u.cil)){
      const k=kandidati(x,{relax:true})[0];
      if(k){poloz(x,k);opravy.push(`${x.j}: přidána ${k.kratsi?'kratší ':''}rezervace ${DN[k.d]} ${k.a}–${k.b}`);zmena=true;continue}
      let ext=null;for(const c of x.bl){const zb=x.cil-x.dost,[,dmax]=x.dl[c.d];
        for(const [a,b] of Array.from({length:zb},(_,i)=>zb-i).flatMap(e=>[[c.a-e,c.b],[c.a,c.b+e]])){
          if(a<H0||b>H1||b-a>Math.min(dmax,10))continue;const na=a<c.a?[a,c.a]:[c.b,b];
          let ok=true;for(let h=na[0];h<na[1];h++)if(!x.free[c.d][h-H0]||obs[c.ci][c.d][h-H0])ok=false;
          if(!ok||!split(b-a,x.ps))continue;for(let h=c.a;h<c.b;h++)obs[c.ci][c.d][h-H0]=null;const m=mezery(c.ci,c.d,a,b);for(let h=c.a;h<c.b;h++)obs[c.ci][c.d][h-H0]=x.j;
          if(m&&!ext)ext={c,a,b}}}
      if(ext){const c=ext.c;zvedni(x,c);poloz(x,{ci:c.ci,d:c.d,a:ext.a,b:ext.b,L:ext.b-ext.a});opravy.push(`${x.j}: ${DN[c.d]} prodlouženo na ${ext.a}–${ext.b}`);zmena=true;continue}
      let hotovo=false;
      for(const y of U){if(y===x||hotovo)continue;for(const c of y.bl.slice()){
          zvedni(y,c);const kx=kandidati(x,{relax:true}).find(q=>q.ci===c.ci&&q.d===c.d&&q.a<c.b&&c.a<q.b);
          if(kx){poloz(x,kx);const ky=kandidati(y).find(q=>q.L===c.L);
            if(ky){poloz(y,ky);opravy.push(`${x.j}: rezervace ${DN[kx.d]} ${kx.a}–${kx.b} místo ${y.j}, ${y.j} přesunut(a) na ${DN[ky.d]} ${ky.a}–${ky.b}`);hotovo=zmena=true;break}
            zvedni(x,kx)}
          poloz(y,c)}}
    }
    if(!zmena)break}
  // důvody a poznámky
  U.forEach(x=>{x.bl.sort((a,b)=>a.d-b.d||a.a-b.a);
    x.bl.forEach(c=>{c.sm=split(c.L,x.ps);if(c.L<x.dl[c.d][0])x.pozn.push(`${DN[c.d]} ${c.L} h je méně než nejkratší doba v kuse (${x.dl[c.d][0]} h)`)});
    if(x.dost<x.cil){const zb=x.cil-x.dost,vd=x.free.reduce((s,r,d)=>s+(x.dl[d]?Math.min(r.filter(Boolean).length,x.dl[d][1],10):0),0);
      x.duvod=vd<x.cil?'málo volných hodin holiče (v ostatních časech nemůže)':'v hodinách, kdy může, jsou křesla plná nebo by vznikla mezera kratší než 3 h';x.chybi=zb}});
  // návrhy pro plánovače u toho, co se nevešlo: konkrétní kroky, i takové, které poruší pravidlo o mezeře kratší než 3 h
  const mezT=(ci,d,a,b)=>{let ra=a,rb=b;while(ra>H0&&!obs[ci][d][ra-1-H0])ra--;while(rb<H1&&!obs[ci][d][rb-H0])rb++;
    return [[ra,a],[b,rb]].filter(([p,q])=>q-p>0&&q-p<3).map(([p,q])=>`na ${KR[ci].kod} zůstane ${DN[d]} ${p}–${q} (${q-p} h) nevyužitelné`)};
  U.filter(x=>x.dost<x.cil).forEach(x=>{const zb=x.cil-x.dost;x.navrhy=[];
    x.bl.forEach(c=>{const cap=Math.min(x.dl[c.d][1],10);
      [-1,1].forEach(sm=>{const hot={};for(let e=Math.min(zb,cap-c.L);e>=1;e--){const a=sm<0?c.a-e:c.a,b=sm>0?c.b+e:c.b,na=sm<0?[a,c.a]:[c.b,b];
        if(a<H0||b>H1)continue;let ok=true;const kdo=new Set();for(let h=na[0];h<na[1];h++){if(!x.free[c.d][h-H0])ok=false;const o=obs[c.ci][c.d][h-H0];if(o)kdo.add(o)}
        if(!ok)continue;const co=`${DN[c.d]} ${c.a}–${c.b} prodloužit na ${a}–${b} (${KR[c.ci].kod})`;
        if(!kdo.size){if(hot.v)continue;hot.v=1;for(let h=c.a;h<c.b;h++)obs[c.ci][c.d][h-H0]=null;const m=mezT(c.ci,c.d,a,b);for(let h=c.a;h<c.b;h++)obs[c.ci][c.d][h-H0]=x.j;
          x.navrhy.push({e,t:co,por:m.length?'poruší pravidlo o mezeře: '+m.join(', '):'bez porušení pravidel'})}
        else if(kdo.size===1&&[...kdo][0][0]!=='#'&&!hot.p){const y=U.find(u=>u.j===[...kdo][0]),yc=y&&y.bl.find(q=>q.ci===c.ci&&q.d===c.d&&q.a<na[1]&&na[0]<q.b);if(!yc)continue;
          // sousední rezervaci jiného holiče přesunout ve stejný čas na jiné křeslo
          const ci2=y.kres.find(k=>k!==c.ci&&volno(k,c.d,yc.a,yc.b));if(ci2==null||yc.a<na[0]&&sm<0||yc.b>na[1]&&yc.a<na[0])continue;
          const zbyde=sm>0?[b,yc.b]:[yc.a,a],m2=mezT(ci2,c.d,yc.a,yc.b),m1=zbyde[1]-zbyde[0]>0&&zbyde[1]-zbyde[0]<3?[`na ${KR[c.ci].kod} zůstane ${DN[c.d]} ${zbyde[0]}–${zbyde[1]} (${zbyde[1]-zbyde[0]} h) nevyužitelné`]:[];
          hot.p=1;x.navrhy.push({e,t:`${co} a rezervaci ${y.j} ${DN[c.d]} ${yc.a}–${yc.b} přesunout z ${KR[c.ci].kod} na ${KR[ci2].kod}`,por:[...m1,...m2].length?'poruší pravidlo o mezeře: '+[...m1,...m2].join(', '):'bez porušení pravidel, '+y.j+' změní křeslo'})}}})});
    x.navrhy.sort((p,q)=>q.e-p.e)});
  const poc=t=>U.reduce((s,x)=>s+x.bl.reduce((q,c)=>q+c.sm.filter(v=>v===t).length,0),0);
  return {U,KR,ND,obs,opravy,fixy,bezNm,cil:U.reduce((s,x)=>s+x.cil,0),dost:U.reduce((s,x)=>s+x.dost,0),poc:{3:poc(3),4:poc(4),5:poc(5)},
    stridani:V.holici.some(o=>o.v2&&o.v2.data&&o.v2.data.hodiny&&o.v2.data.hodiny.sudy)};
}
if(typeof module!=='undefined')module.exports={smSpocti};

/* ===== obrazovka ===== */
function vSimulace(){
  setTimeout(()=>{if(SM.V)smKresli();else smNacti()},0);
  return `<div class="karta sm"><style>
.sm table{border-collapse:collapse;width:100%}.sm th,.sm td{border:1px solid var(--li);padding:3px 6px;text-align:left;vertical-align:top;font-size:12.5px}.sm th{background:var(--tl)}
.sm .r{text-align:right}.sm h3{font-size:14.5px;margin:18px 0 6px}.sm .sc{overflow-x:auto}
.sm .sm-w{background:#fff3cd;color:#3d3000;border-radius:6px;padding:8px 10px;margin:8px 0}.sm tr.sm-pl td,.sm td.sm-pl,.sm span.sm-pl{background:#fde0dc;color:#5c1410}.sm td.sm-ok,.sm span.sm-ok{background:#e3f2e6;color:#123d1c}
.sm .sm-o{color:var(--se)}.sm .sm-pl .sm-o,.sm .sm-ok .sm-o,.sm .sm-pl.sm-o,.sm .sm-ok.sm-o{color:inherit;opacity:.8}.sm .sm-n label{display:block;margin:4px 0;padding:6px 8px;border:1px solid var(--li);border-radius:6px;cursor:pointer}.sm .sm-n input{margin-right:6px}
.sm .sm-z{display:inline-block;font-size:11px;border-radius:4px;padding:0 5px;background:var(--tl);border:1px solid var(--li)}.sm .sm-z.v2{background:#e3f2e6;color:#123d1c;border-color:#9cc8a6}
.sm textarea{width:100%;min-height:70px;margin-top:6px;box-sizing:border-box;font:inherit}
</style><h2>Simulace rozpisu <span class="mala">(počítá se živě z databáze, nic se neukládá)</span></h2><div id="smObsah"><p class="mala">Načítám…</p></div></div>`;
}
async function smNacti(){
  const el=()=>document.getElementById('smObsah');
  try{
    await nactiSkript('https://cdn.jsdelivr.net/npm/@supabase/supabase-js@2.45.4/dist/umd/supabase.min.js');
    const sb=SB||(SB=(typeof logObal==='function'?logObal:x=>x)(supabase.createClient(SB_URL,SB_KEY)));
    const {data:{session}}=await sb.auth.getSession();
    if(!session){if(el())el().innerHTML='<p>Simulaci vidí jen přihlášený majitel nebo admin. <a href="prehledy/">Přihlásit se e-mailem v Přehledech</a>, pak se sem vrátit.</p>';return}
    const {data,error}=await sb.rpc('app_simulace_vstupy');
    if(error){if(el())el().innerHTML='<p class="sm-w">Databáze data nevydala: '+esc(error.message)+'</p>';return}
    SM.V=data;smKresli();
  }catch(e){if(el())el().innerHTML='<p class="sm-w">Nepodařilo se načíst: '+esc(e.message||e)+'</p>'}
}
const smDat=s=>{if(!s)return '';const d=new Date(s);return d.getDate()+'. '+(d.getMonth()+1)+'. '+d.getFullYear()};
const smCas=s=>{const d=new Date(s);return smDat(s)+' '+String(d.getHours()).padStart(2,'0')+':'+String(d.getMinutes()).padStart(2,'0')};
function smKresli(){
  const el=document.getElementById('smObsah');if(!el||!SM.V)return;
  const V=JSON.parse(JSON.stringify(SM.V)),R=SM.R=smSpocti(V,SM.par),{U,KR,obs}=R,DN=SM_DN.slice(0,R.ND),VIK=R.ND>5,H0=SM_H0,NH=SM_NH;
  const smT=c=>{let a=c.a;return c.sm.map(v=>{const t=`${a}–${a+v}`;a+=v;return t}).join(' + ')};
  const zd={v2:'nový dotazník',v1:'1. dotazník',nic:'bez dotazníku'},nV2=U.filter(x=>x.zdroj==='v2').length;
  let h=`<p><b>Stav k ${smCas(SM.V.kdy)}.</b> ${U.length} holičů s rezervacemi mimo fix, cíl ${R.cil} h týdně, přiděleno <b>${R.dost} h</b> (${R.cil?Math.round(R.dost/R.cil*100):0} %). Rezervací 3h: ${R.poc[3]}, 4h: ${R.poc[4]}, 5h: ${R.poc[5]}.
   Nový dotazník po hodinách vyplnilo ${nV2} z ${U.length}; u ostatních se počítá z 1. dotazníku a z rezervací střihu v Reservantu (${smDat(SM.V.rez_od)} – ${smDat(SM.V.rez_do)}).
   <button type="button" class="tl mal" data-sm="znovu">Načíst znovu z databáze</button>
   ${R.stridani?`<span style="white-space:nowrap">Týden: <button type="button" class="tl mal${SM.par==='S'?' on':''}" data-sm="S">sudý</button> <button type="button" class="tl mal${SM.par==='L'?' on':''}" data-sm="L">lichý</button></span>`:''}</p>
  <details><summary class="mala">Jak se počítá</summary><p class="mala">Hodiny týdně, křesla a fixní bloky jsou z rozhodnutí o nájmu. Fixní bloky se zapíšou na křesla jako první. Volné hodiny holiče = Po–Pá 8–20 bez hodin, kdy nemůže, a bez jeho fixu${VIK?'; sobota a neděle jen u toho, kdo si je v Chci stříhat sám vyplnil, a jen na křeslech '+[...new Set(KR.filter(k=>k.vik).map(k=>k.prov))].map(p=>typeof provN==='function'?provN(p):p).join(', '):''}; den bez vyplněného počtu hodin v kuse = nestříhá.
   Kdo vyplnil nový dotazník, má přednost v hodinách „určitě chci“, pak „spíše chci“, a platí jeho pořadí křesel; u ostatních mají přednost hodiny, kdy podle Reservanta skutečně stříhal, a pořadí křesel je odvozené (vlastní křeslo, pak křesla s nejvíc volným místem).
   Holiči jdou po kolech po jedné rezervaci, první vždy ${typeof provozni==='function'&&provozni()?'ten':'holič s vyšší osobní předností (záložka Přednost), pak ten'}, kdo má splněno nejméně. Rezervace nesmí na křesle nechat mezeru kratší než 3 hodiny. Den se pak rozloží na rezervace 3, 4 a 5 hodin.</p></details>
  ${R.bezNm.length?`<div class="sm-w">V 1. dotazníku nevyplnil(a), kdy nemůže, a rezervace mimo fix dostává: <b>${R.bezNm.map(esc).join(', ')}</b>. Počítá se, že může kdykoli Po–Pá 8–20, dokud nevyplní nový dotazník.</div>`:''}
  <h3>Holiči s rezervací křesla</h3><div class="sc"><table><tr><th>Holič</th><th>Kde</th><th>Podle čeho</th><th class="r">Cíl h</th><th class="r">Přiděleno h</th><th>Rezervace křesla</th><th class="r">3h</th><th class="r">4h</th><th class="r">5h</th><th>Pořadí křesel</th><th>Poznámka</th></tr>`;
  U.slice().sort((a,b)=>a.j.localeCompare(b.j,'cs')).forEach(x=>{const c=t=>x.bl.reduce((q,b)=>q+b.sm.filter(v=>v===t).length,0);
    h+=`<tr class="${x.dost<x.cil?'sm-pl':''}"><td><b>${esc(x.j)}</b>${x.pr&&!(typeof provozni==='function'&&provozni())?` <span class="sm-z">přednost ${x.pr}</span>`:''}</td><td>${x.prov==='OBE'?'obě':x.prov==='OP'?'Old Place':'Zverimex'}</td><td><span class="sm-z ${x.zdroj}">${zd[x.zdroj]}</span>${x.kdy?` <span class="sm-o">${smDat(x.kdy)}</span>`:''}</td><td class="r">${x.cil}</td><td class="r">${x.dost}</td><td>${x.bl.map(b=>`${DN[b.d]} ${smT(b)} (${KR[b.ci].kod})`).join('<br>')||'–'}</td><td class="r">${c(3)}</td><td class="r">${c(4)}</td><td class="r">${c(5)}</td><td>${x.kres.map(ci=>KR[ci].kod).join(' › ')}${x.pref.length?' <span class="sm-o">(z dotazníku: '+x.pref.map(esc).join(', ')+')</span>':''}</td><td>${esc([x.chybi?`chybí ${x.chybi} h: ${x.duvod}`:'',...x.pozn].filter(Boolean).join('; '))}</td></tr>`});
  const nev=U.filter(x=>x.dost<x.cil);
  h+=`</table></div><h3>Nevešlo se – návrhy řešení</h3><div class="sm-n" id="smNev">${nev.length?`<p class="mala">U každé položky klikněte na řešení (jde jich zkombinovat víc). Návrhy smí porušit pravidlo o mezeře kratší než 3 h na křesle; u každého je napsáno, co přesně poruší. Výběr se nikam neukládá – tlačítkem ho zkopírujete.</p>`
    +nev.map(x=>`<div data-j="${esc(x.j)}"><p><b>${esc(x.j)}</b>: chybí ${x.chybi} h z ${x.cil} – ${esc(x.duvod)}</p>${x.navrhy.map(q=>`<label><input type="checkbox" value="${esc('+'+q.e+' h: '+q.t)}"><b>+${q.e} h</b>: ${esc(q.t)} – ${esc(q.por)}</label>`).join('')}<label><input type="checkbox" value="nechat tak">nechat tak (${esc(x.j)} bude mít ${x.dost} h místo ${x.cil} h)</label></div>`).join('')
    +`<button type="button" class="tl" data-sm="kop">Zkopírovat výběr</button> <span id="smStav" class="mala"></span><textarea id="smVyst" readonly placeholder="Sem se po kliknutí vypíše výběr."></textarea>`:'<p>Všem holičům vyšel celý cíl hodin.</p>'}</div>
  <h3>Fixní bloky (z rozhodnutí o nájmu, neplánují se)</h3><div class="sc"><table><tr><th>Holič</th><th class="r">Hodin týdně</th><th>Fixní bloky</th></tr>${R.fixy.map(f=>`<tr><td><b>${esc(f.j)}</b></td><td class="r">${f.h}</td><td>${[...new Set(f.bl.map(b=>b[3]))].map(k=>`<b>${esc(k)}</b>: ${f.bl.filter(b=>b[3]===k).map(([d,a,b])=>`${DN[d]} ${a}–${b}`).join(', ')}`).join('; ')}${f.hs?` + ${f.hs} h rezervací mimo fixní bloky`:''}</td></tr>`).join('')}</table></div>
  <h3>Křesla po dnech</h3><div class="sc"><table><tr><th>Křeslo</th>${DN.map(d=>`<th>${d}</th>`).join('')}</tr>`;
  KR.forEach((k,ci)=>{h+=`<tr><td><b>${esc(k.kod)}</b>${k.nazev&&k.nazev!==k.kod?' '+esc(k.nazev):''}</td>${DN.map((_,d)=>{if(d>4&&!k.vik)return '<td class="sm-o">–</td>';const o=obs[ci][d],v=[];let i=0;while(i<NH){let j=i;while(j<NH&&o[j]===o[i])j++;
      const kdo=o[i];if(kdo&&kdo[0]!=='#'){const x=U.find(u=>u.j===kdo),b=x.bl.find(q=>q.ci===ci&&q.d===d&&q.a===i+H0);v.push(b?`${smT(b)} ${esc(kdo)}`:`${i+H0}–${j+H0} ${esc(kdo)}`)}
      else v.push(kdo?`<span class="sm-o">${i+H0}–${j+H0} ${esc(kdo.slice(1))} (fix)</span>`:`<span class="${j-i<3?'sm-pl':'sm-ok'}">${i+H0}–${j+H0} volno</span>`);i=j}
      return `<td>${v.join('<br>')}</td>`}).join('')}</tr>`});
  h+=`</table></div><p class="mala">Zeleně volný čas aspoň 3 h, červeně zbytek kratší než 3 h (daný fixními bloky), šedě fixní bloky.</p><h3>Obsazenost křesel po hodinách (obsazeno / křesel)</h3>`;
  [...new Set(KR.map(k=>k.prov))].forEach(p=>{const ks=KR.map((k,ci)=>k.prov===p?ci:-1).filter(i=>i>=0);if(!ks.length)return;
    h+=`<div class="sc"><table><tr><th>${esc(typeof provN==='function'?provN(p):p)}</th>${DN.map(d=>`<th class="r">${d}</th>`).join('')}</tr>${Array.from({length:NH},(_,i)=>`<tr><td>${i+H0}–${i+H0+1}</td>${DN.map((_,d)=>{const kd=ks.filter(ci=>d<5||KR[ci].vik);if(!kd.length)return '<td class="r sm-o">–</td>';const z=kd.filter(ci=>obs[ci][d][i]).length;return `<td class="r${z===kd.length?' sm-pl':z===0?' sm-ok':''}">${z}/${kd.length}</td>`}).join('')}</tr>`).join('')}</table></div><br>`});
  h+=`<h3>Opravné kolo</h3><p>${R.opravy.length?R.opravy.map(esc).join('<br>'):'Nebylo potřeba nic opravovat.'}</p>`;
  if(matchMedia('(max-width:700px)').matches){const nev=U.filter(x=>x.chybi>0),pc=R.cil?Math.round(R.dost/R.cil*100):0;
    h=`<div class="dz-g" id="smSouhrn"><div class="dz" style="border-color:#1a7a3a"><div class="dz-j">${R.dost} z ${R.cil} h</div><div class="mala">přiděleno · ${pc} %</div></div><div class="dz"${nev.length?' style="border:2px solid #c0392b"':''}><div class="dz-j">${nev.length} z ${U.length}</div><div class="mala">holičům chybí hodiny</div></div>${nev.map(x=>`<div class="dz"><div class="dz-j">${esc(x.j)}</div><div class="mala">chybí ${x.chybi} h z ${x.cil}</div></div>`).join('')}</div><details style="margin-top:10px"><summary><b>Celá tabulka a návrhy</b></summary>${h}</details>`}
  el.innerHTML=h;
}
if(typeof document!=='undefined')document.addEventListener('click',e=>{const t=e.target.closest('[data-sm]');if(!t)return;const a=t.dataset.sm;
  if(a==='znovu'){SM.V=null;document.getElementById('smObsah').innerHTML='<p class="mala">Načítám…</p>';smNacti();return}
  if(a==='S'||a==='L'){SM.par=a;smKresli();return}
  if(a==='kop'){const o=['Kabinet – simulace rozpisu, řešení nevešlých položek (stav k '+smCas(SM.V.kdy)+')'];
    document.querySelectorAll('#smNev div[data-j]').forEach(p=>{const v=[...p.querySelectorAll('input:checked')].map(i=>i.value);if(v.length)o.push(p.dataset.j+': '+v.join(' + '))});
    const ta=document.getElementById('smVyst');ta.value=o.join('\n');ta.focus();ta.select();let ok=false;try{ok=document.execCommand('copy')}catch(x){}
    document.getElementById('smStav').textContent=ok?'Zkopírováno.':'Text je v poli – označte ho a zkopírujte (Ctrl+C).'}});

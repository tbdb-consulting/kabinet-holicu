/* Společné jádro výpočtu (Keksa 1. 12. 2026, sjednocení kalkulačních stránek):
   rozdělení bloků podle přání a priority, ceník hodiny křesla a nájem holiče.
   Bez dat a bez vykreslování – stránky mu předají data (z databáze) a nastavení. Hodiny 7–21 (index h-7), dny 0–4 = Po–Pá. */
(function(g){
'use strict';
const DK=['Po','Ut','St','Ct','Pa'], HODINY=[7,8,9,10,11,12,13,14,15,16,17,18,19,20,21], OKRAJ=[7,20,21], TYD_MES=4.33;
const KONEC={OP:22,ZV:20};
// hranice bloků křesla podle režimu (okrajová 7–8 vždy, 20–22 jen Old Place)
function hranice(rezim,prov){
  // '3h+4h+5h' (Keksa 4. 12. 2026): bez pevné mřížky – volný čas křesla se skládá ze 3h, 4h a 5h směn, hranice po hodinách
  const zaklad={'3h+4h+5h':[8,9,10,11,12,13,14,15,16,17,18,19,20],'4h':[8,12,16,20],'3h':[8,11,14,17,20],'8–15 + 15–20':[8,15,20],'9–15 + 15–20':[8,9,15,20],'8–13 + 13–20':[8,13,20]}[rezim];
  if(!zaklad)return null;
  return [7,...zaklad,...(KONEC[prov]===22?[22]:[])];
}
// účastník rozdělování z odpovědi dotazníku: cíl hodin (varianta podle preferované délky), délka směny, úroveň přání po hodinách
function ucastnik(o,prov){
  // 6h blok na prvním místě = dva 3h bloky za sebou (Keksa 4. 12. 2026): počítá se ve 3h směnách a den smí mít až 6 hodin
  const b=o.bloky||{},s=b.smeny_tyden||{},sest=+(b.poradi||[])[0]===6,p0=(b.poradi||[]).find(x=>x===3||x===4)||4,pref=sest&&(+s[3]||0)>0?3:p0,n=+s[pref]||0;
  const del=Object.values(o.delka||{});
  const den=del.length?[Math.min(...del.map(x=>+x.min)),Math.max(...del.map(x=>+x.max))]:[pref,pref];
  if(sest){den[0]=Math.min(den[0],3);den[1]=Math.max(den[1],6)}
  const delky=[3,4].filter(x=>(+s[x]||0)>0),pouzit=delky.length?delky:[3,4];
  const L=DK.map(d=>HODINY.map(h=>{
    if(h>=KONEC[prov])return -1;
    if((o.nemuzu?.[d]||[]).map(Number).includes(h))return -1;
    if(OKRAJ.includes(h))return 1;                       // okrajové časy jen pro toho, kdo je chce (zatím z dotazníku nejde poznat)
    let m=0;pouzit.forEach(bl=>Object.entries(b.prani?.[bl]?.[d]||{}).forEach(([z,v])=>{if(v!=null&&+z<=h&&h<+z+bl)m=Math.max(m,+v)}));
    return m}));
  return {j:o.jmeno,prov,cil:n*pref,den,L};
}
// rozdělení: v každém kole jde první ten, kdo má nejmenší splnění minus síla přednosti × skóre; blok = souvislý úsek mezi hranicemi křesla
// blok (nepovinné): pro každé křeslo množina dnů 0–4, kdy je celé obsazené výhradním holičem (Keksa 3. 12. 2026)
// pevne (nepovinné): [{j,d,a,b,ci?}] pevné úseky holičů po hodinách – přidělí se první, na volné křeslo s nejmenší ztrátou
// (úseky křesla, do kterých pevný blok zasahuje, jsou pak obsazené celé; Keksa 3. 12. 2026)
// vlast (nepovinné): pro každé křeslo jména holičů, kterým podle názvu patří (např. „Tomovo“ → Tom); svému holiči se dává přednost,
// ostatní se mu mírně vyhýbají (Keksa 3. 12. 2026)
// kolik hodin z volného úseku délky L jde obsadit směnami 3, 4 a 5 h (1 a 2 h nic, od 3 h vše)
const kryti=L=>L<3?0:L;
// rozložení volného úseku a–b na směny: 5 h jako jedna 5h směna, jinak 3h a 4h (co nejvíc 4h); úsek pod 3 h zůstane vcelku
function dlazba(a,b){const c=kryti(b-a),o=[];if(!c||c===5)return [[a,b]];let n4=Math.floor(c/4);while((c-4*n4)%3)n4--;let x=a;
  for(let i=0;i<n4;i++){o.push([x,x+4]);x+=4}for(let i=0;i<(c-4*n4)/3;i++){o.push([x,x+3]);x+=3}if(x<b)o.push([x,b]);return o}
function rozdel(U,kresla,sk,sila,blok,pevne,vlast){
  const mojeK=(ci,j)=>!!(vlast&&vlast[ci]&&vlast[ci].includes(j)),ciziK=(ci,j)=>!!(vlast&&vlast[ci]&&vlast[ci].length&&!vlast[ci].includes(j));
  U=U.map(x=>Object.assign({},x,{dost:0,dny:new Set(),smeny:[]}));
  // blok[ci]: Set dnů (celý den obsazený), nebo pole výhradních úseků [[den, od, do]] – obsadí úseky křesla, do kterých zasahují (Keksa 3. 12. 2026)
  const K=kresla.map((h,ci)=>({h,obs:[0,1,2,3,4].map(d=>{const o={},bl=blok&&blok[ci];
    if(bl instanceof Set){if(bl.has(d))h.forEach((_,q)=>o[q]='#')}
    else if(Array.isArray(bl))bl.forEach(([dd,a,b])=>{if(dd===d)for(let q=0;q<h.length-1;q++)if(h[q]<b&&a<h[q+1])o[q]='#'});
    return o})}));
  (pevne||[]).slice().sort((x,y)=>(y.ci!=null)-(x.ci!=null)).forEach(p=>{   // nejdřív pevné bloky na konkrétním křesle
  const x=U.find(u=>u.j===p.j);if(!x||!(p.b>p.a))return;let best=null;
    K.forEach((k,ci)=>{if(p.ci!=null&&ci!==p.ci)return;   // pevný blok na konkrétním křesle
      const H=k.h,q=[];for(let i=0;i<H.length-1;i++)if(H[i]<p.b&&p.a<H[i+1])q.push(i);
      if(!q.length||H[q[0]]>p.a||H[q[q.length-1]+1]<p.b||q.some(i=>k.obs[p.d][i]))return;
      const z=H[q[q.length-1]+1]-H[q[0]]-(p.b-p.a)-(mojeK(ci,p.j)?100:0)+(ciziK(ci,p.j)?20:0);if(!best||z<best.z)best={ci,q,z}});
    if(!best)return;best.q.forEach(i=>K[best.ci].obs[p.d][i]=x.j);x.dost+=p.b-p.a;x.dny.add(p.d);x.smeny.push([p.d,p.a,p.b,best.ci,1])});
  for(let kolo=0;kolo<30;kolo++){let nekdo=false;
    const por=U.filter(x=>x.cil>0).sort((a,b)=>(a.dost/a.cil-sila*(sk[a.j]||0))-(b.dost/b.cil-sila*(sk[b.j]||0))||a.j.localeCompare(b.j,'cs'));
    for(const x of por){const zb=x.cil-x.dost;if(zb<=0)continue;const [dmin,dmax]=x.den,tgt=Math.max(dmin,Math.min(dmax,zb));let best=null;
      K.forEach((k,ci)=>{const H=k.h;for(let d=0;d<5;d++){if(x.dny.has(d))continue;
        for(let i=0;i<H.length-1;i++)for(let j=i+1;j<H.length;j++){const a=H[i],b=H[j],L=b-a;
          if(L>dmax+1||L>zb+1)break;let obs=false;for(let q=i;q<j;q++)if(k.obs[d][q])obs=true;if(obs)break;
          const lv=[];for(let h=a;h<b;h++)lv.push(x.L[d][h-7]??-1);if(Math.min(...lv)<2)break;
          if(H.flex){   // křeslo bez mřížky: směna 8–20 aspoň 3 h (3h, 4h, 5h nebo jejich spojení), která ve volném úseku nenechá nepoužitelnou mezeru navíc
            if(a<8||b>20||kryti(L)!==L)continue;let ra=i,rb=j;while(ra>0&&H[ra-1]>=8&&!k.obs[d][ra-1])ra--;while(rb<H.length-1&&H[rb+1]<=20&&!k.obs[d][rb])rb++;
            if(L+kryti(a-H[ra])+kryti(H[rb]-b)!==kryti(H[rb]-H[ra]))continue}
          const s=lv.reduce((p,c)=>p+c,0)/lv.length*10-Math.abs(L-tgt)*2-(L<dmin?15:0)+(mojeK(ci,x.j)?4:0)-(ciziK(ci,x.j)?2:0)+(x.smeny.some(m=>m[3]===ci)?3:0);   // stejné křeslo jako v jiný den = holič se nestěhuje (Keksa 4. 12. 2026)
          if(!best||s>best.s)best={s,ci,d,i,j}}}});
      if(best){const k=K[best.ci];for(let q=best.i;q<best.j;q++)k.obs[best.d][q]=x.j;const a=k.h[best.i],b=k.h[best.j];
        x.dost+=b-a;x.dny.add(best.d);x.smeny.push([best.d,a,b,best.ci]);nekdo=true}}
    if(!nekdo)break}
  return U;
}
// skóre priority: kritéria v pořadí, každé váží dvakrát víc než následující, hodnoty normované na 0–1
function skore(hodnoty,poradi,zap){
  const z=poradi.filter(k=>zap[k]),n=z.length,v={};z.forEach((k,i)=>v[k]=Math.pow(2,n-1-i));
  const sum=Object.values(v).reduce((a,b)=>a+b,0)||1,mx={},r={},jm=Object.keys(hodnoty);
  z.forEach(k=>{mx[k]=Math.max(1e-9,...jm.map(j=>+hodnoty[j][k]||0))});
  jm.forEach(j=>{let s=0;z.forEach(k=>s+=v[k]*(+hodnoty[j][k]||0)/mx[k]);r[j]=s/sum});
  return {skore:r,vahy:Object.fromEntries(z.map(k=>[k,v[k]/sum]))};
}
// pásmo hodiny podle atraktivity – 4 pásma, SPOLEČNÁ pro Old Place a Zverimex (Keksa 1. 12. 2026, varianta B):
// hodiny Po–Pá 8–20 obou provozoven v jednom pořadí podle atraktivity, po čtvrtinách 1 nejoblíbenější, 2 oblíbené,
// 3 méně oblíbené, 4 neoblíbené; okrajové časy 7–8 a 20–22 vždy 4 (Zverimex má po 20 h zavřeno)
function pasma(pop){
  const P={},sl=[];['OP','ZV'].forEach(pr=>{for(let d=0;d<5;d++)for(let h=8;h<20;h++)sl.push([pr,d,h,pop[pr+'-'+d+'-'+h]||0])});
  sl.sort((a,b)=>a[3]-b[3]);const n=sl.length;sl.forEach(([pr,d,h],i)=>P[pr+'-'+d+'-'+h]=i<n/4?4:i<n/2?3:i<3*n/4?2:1);
  ['OP','ZV'].forEach(pr=>{for(let d=0;d<5;d++)OKRAJ.forEach(h=>P[pr+'-'+d+'-'+h]=4)});
  return P;
}
// ceník: režim jednotna / pasma / pasmamm / pomer; s cílem příjmu (nacil) se volný parametr dopočítá bisekcí
// režim trzba (Keksa 1. 12. 2026): cena = p × T × Z × P^β – stejný podíl p z očekávané tržby holiče (Z = vytíženost zákazníky z Reservanta,
// T = tržba za hodinu se zákazníkem), korigovaný převisem P (poptávka holičů na sdílené křeslo) se silou β; p se dopočítá na cíl příjmu
function hodnotaTrzby(c,Z,P){const b=+c.beta||0,V={};new Set([...Object.keys(Z||{}),...Object.keys(P||{})]).forEach(k=>V[k]=(Z[k]||0)*Math.pow(Math.max(0,P[k]||0),b));return V}
// varianta B – Podle zájmu o křeslo: cena = x × P^γ (P = zájem holičů na sdílené křeslo, γ = citlivost), x se dopočítá na cíl příjmu
function hodnotaZajmu(c,P){const g=+c.gama||0,V={};Object.keys(P||{}).forEach(k=>V[k]=Math.pow(Math.max(0,P[k]||0),g));return V}
function cenik(c,pop,pasmo,hodinyProVyber,cil,ZP){
  const mn=+c.cMin,mx=Math.max(+c.cMin,+c.cMax),r={1:+c.r1,2:+c.r2,3:+c.r3,4:+c.r4},V=k=>pop[k]||0;
  const vs=Object.keys(pasmo).map(V),vmin=Math.min(...vs),vmax=Math.max(...vs)||1;
  const f={jednotna:x=>k=>x,pasma:x=>k=>x*r[pasmo[k]],pasmamm:x=>k=>{const y=Math.min(mx,Math.max(mn,x));return ({1:mx,2:y,3:(y+mn)/2,4:mn})[pasmo[k]]},   // 1 = nejvyšší, 4 = nejnižší, 2 volné, 3 mezi 2 a nejnižší
           pomer:x=>k=>Math.min(mx,Math.max(mn,x*V(k))),
           trzba:x=>k=>Math.min(mx,Math.max(mn,x*(+c.trzbaH||0)*((ZP&&ZP.V[k])||0))),
           zajem:x=>k=>Math.min(mx,Math.max(mn,x*((ZP&&ZP.V[k])||0)))}[c.cena]||(x=>k=>x);
  // položka = klíč hodiny (1 h týdně), nebo [klíč, hodin týdně]; klíč 'vikend' = hodina o víkendu
  const pol=hodinyProVyber.map(k=>Array.isArray(k)?k:[k,1]),W={};pol.forEach(([k,w])=>{if(k!=='vikend')W[k]=(W[k]||0)+w});
  // Varianta A jako ceník ve 4 pásmech (Keksa 2. 12. 2026): cena pásma = vážený průměr cen jeho hodin (váha = odstříhané hodiny), po 5 Kč
  const doPasem=c.cena==='trzba'&&!!+c.pasmaCen;
  // poledne (c.poledne): u přesné ceny hodiny 12–14 nejméně nejnižší cena 3. pásma; v ceníku po pásmech to zajistí pásmo samo
  const podlaha=g=>{if(!+c.poledne||c.cena!=='trzba')return g;const p3=Object.keys(pasmo).filter(k=>pasmo[k]===3).map(g),f3=p3.length?Math.min(...p3):0;
    return k=>{const h=+String(k).split('-')[2];return h>=12&&h<14?Math.max(g(k),f3):g(k)}};
  const zaPasma=g=>{if(!doPasem)return podlaha(g);const s={};Object.keys(pasmo).forEach(k=>{if(vo!=null&&okrK(k))return;const p=pasmo[k],a=s[p]||(s[p]=[0,0,0,0]),v=g(k),w=W[k]||0;a[0]+=v*w;a[1]+=w;a[2]+=v;a[3]++});
    const cp={};Object.entries(s).forEach(([p,a])=>cp[p]=Math.round((a[1]?a[0]/a[1]:a[2]/a[3])/5)*5);
    const fn=k=>pasmo[k]!=null?cp[pasmo[k]]:g(k);fn.ceny=cp;return fn};
  // víkend (Keksa 2. 12. 2026): průměrná sazba všedních hodin vážená odstříhanými hodinami a započítá se do cíle příjmu; volitelně nejnižší sazba
  // víkend a okrajové časy za cenu hodiny v bloku (Keksa 4. 12. 2026): c._vo = sazba z Nastavení, nebo vypočtená cena bloku
  const vo=c.vikend==='blok'&&+c._vo>0?+c._vo:null,okrK=k=>{const h=+String(k).split('-')[2];return h<8||h>=20};
  const sazbaVik=g=>{if(vo!=null)return vo;if(c.vikend==='min')return mn;let s=0,h=0;pol.forEach(([k,w])=>{if(k!=='vikend'){s+=g(k)*w;h+=w}});return h?s/h:mn};
  // varianta G – jednotná cena hodiny v bloku (Keksa 4. 12. 2026): každá hodina za c._blok (vypočtená cena bloku), víkend a okrajové časy za c._vo
  if(c.cena==='blok'&&+c._blok>0){const b=+c._blok,pv=vo!=null?vo:b,fn=k=>k==='vikend'||okrK(k)?pv:b;fn.vikend=pv;return {fn,pozn:'',param:b,ceny:null,vikend:pv}}
  const plna=g0=>{const g=zaPasma(g0),pv=sazbaVik(g),fn=k=>k==='vikend'||(vo!=null&&okrK(k))?pv:g(k);fn.ceny=g.ceny||null;fn.vikend=pv;return fn};
  const F=x=>plna(f(x)),vyber=fn=>pol.reduce((s,[k,w])=>s+fn(k)*w,0)*TYD_MES;
  let x=c.cena==='trzba'?(+c.pPodil||0)/100:c.cena==='zajem'?NaN:+c.sazba,pozn='';
  if(c.cena==='pomer'&&!+c.nacil){const fn=plna(k=>mn+(mx-mn)*(V(k)-vmin)/((vmax-vmin)||1));return {fn,pozn,param:null,ceny:null,vikend:fn.vikend}}
  if((+c.nacil||!(x>0))&&cil>0&&pol.length){   // prázdná sazba = dopočítat na cíl příjmu
    let a=0,b=c.cena==='trzba'?5:1000;   // zajem: x = Kč/h při zájmu 1
    if(vyber(F(b))<cil)pozn='Cíl příjmu se v zadaném rozmezí nevybere ani při nejvyšší ceně – zvyš nejvyšší sazbu.';
    else if(vyber(F(0))>cil)pozn='I při nejnižší ceně by se vybralo víc než cíl – sniž nejnižší sazbu.';
    for(let i=0;i<60;i++){const m=(a+b)/2;if(vyber(F(m))<cil)a=m;else b=m}x=b;
  }
  const fn=F(x);return {fn,pozn,param:x,ceny:fn.ceny,vikend:fn.vikend};
}
// Z pro Variantu A (Keksa 2. 12. 2026): Z[klíč] po provozovnách; spol = jedna hodnota za obě provozovny (vážený průměr, váha wt[klíč]),
// hlad = vyhlazení se sousedními hodinami téhož dne 25 / 50 / 25 %
function upravZ(Z,{spol,hlad,wt}={}){
  let R={...Z};
  if(spol){const s={};Object.keys(Z).forEach(k=>{const [,d,h]=k.split('-'),q=d+'-'+h,a=s[q]||(s[q]=[0,0,0,0]),w=wt?(wt[k]||0):1;a[0]+=Z[k]*w;a[1]+=w;a[2]+=Z[k];a[3]++});
    Object.keys(Z).forEach(k=>{const [,d,h]=k.split('-'),a=s[d+'-'+h];R[k]=a[1]?a[0]/a[1]:a[2]/a[3]})}
  // jen uvnitř 8–20 h, okrajové časy 7–8 a 20–22 (málo vytížené) ceny nestahují
  if(hlad){const S={},jadro=h=>h>=8&&h<20;Object.keys(R).forEach(k=>{const [pr,d,h]=k.split('-');if(!jadro(+h)){S[k]=R[k];return}let s=0,w=0;
    [[-1,.25],[0,.5],[1,.25]].forEach(([o,v])=>{const hh=+h+o,q=pr+'-'+d+'-'+hh;if(jadro(hh)&&R[q]!=null){s+=R[q]*v;w+=v}});S[k]=w?s/w:R[k]});R=S}
  return R;
}
// poptávka z přání: každý holič rozloží své hodiny týdně do časů, které chce (stupeň 3 plnou váhou, 2 váhou 0,6);
// součet za hodinu / počet sdílených křesel = kolik křesel by v tu hodinu přání obsadila (stejně jako rozbor dotazníku B1)
function poptavka(U,kresel){
  const P={};U.forEach(x=>{const w=[];for(let d=0;d<5;d++)for(let h=8;h<20;h++){const v=x.L[d][h-7];if(v>=2)w.push([d,h,v===3?1:.6])}
    const sw=w.reduce((s,a)=>s+a[2],0);if(!sw||!x.cil)return;
    w.forEach(([d,h,v])=>{const k=x.prov+'-'+d+'-'+h;P[k]=(P[k]||0)+Math.min(1,x.cil*v/sw)})});
  Object.keys(P).forEach(k=>P[k]/=Math.max(1,kresel[k.split('-')[0]]||1));
  return P;
}
// atraktivita hodiny = váha × vytíženost (Reservanto) + (1 − váha) × poptávka z přání; obě jako podíl křesel (0–1+)
function atraktivita(vyt,popt,vaha){
  const A={},k=new Set([...Object.keys(vyt),...Object.keys(popt)]);
  k.forEach(x=>A[x]=vaha*(vyt[x]||0)+(1-vaha)*(popt[x]||0));
  return A;
}
g.KV={kryti,dlazba,upravZ,hodnotaZajmu,hodnotaTrzby,DK,HODINY,TYD_MES,hranice,ucastnik,rozdel,skore,pasma,cenik,poptavka,atraktivita};
})(window);

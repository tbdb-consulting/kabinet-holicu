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
// blok (nepovinné): pro každé křeslo množina dnů 0–4, kdy je celé obsazené holičem s fixem (Keksa 3. 12. 2026)
// pevne (nepovinné): [{j,d,a,b,ci?}] pevné úseky holičů po hodinách – přidělí se první, na volné křeslo s nejmenší ztrátou
// (úseky křesla, do kterých fixní blok zasahuje, jsou pak obsazené celé; Keksa 3. 12. 2026)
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
  // blok[ci]: Set dnů (celý den obsazený), nebo pole fixních bloků [[den, od, do]] – obsadí úseky křesla, do kterých zasahují (Keksa 3. 12. 2026)
  const K=kresla.map((h,ci)=>({h,obs:[0,1,2,3,4].map(d=>{const o={},bl=blok&&blok[ci];
    if(bl instanceof Set){if(bl.has(d))h.forEach((_,q)=>o[q]='#')}
    else if(Array.isArray(bl))bl.forEach(([dd,a,b])=>{if(dd===d)for(let q=0;q<h.length-1;q++)if(h[q]<b&&a<h[q+1])o[q]='#'});
    return o})}));
  (pevne||[]).slice().sort((x,y)=>(y.ci!=null)-(x.ci!=null)).forEach(p=>{   // nejdřív fixní bloky na konkrétním křesle
  const x=U.find(u=>u.j===p.j);if(!x||!(p.b>p.a))return;let best=null;
    K.forEach((k,ci)=>{if(p.ci!=null&&ci!==p.ci)return;   // fixní blok na konkrétním křesle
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
g.KV={kryti,dlazba,DK,HODINY,TYD_MES,hranice,ucastnik,rozdel,skore};
})(window);

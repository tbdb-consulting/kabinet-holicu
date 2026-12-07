/* Společné jádro výpočtu (Keksa 1. 12. 2026, sjednocení kalkulačních stránek):
   rozdělení bloků podle přání a priority, ceník hodiny křesla a nájem holiče.
   Bez dat a bez vykreslování – stránky mu předají data (z databáze) a nastavení. Hodiny 7–21 (index h-7), dny 0–4 = Po–Pá. */
(function(g){
'use strict';
const DK=['Po','Ut','St','Ct','Pa'], HODINY=[7,8,9,10,11,12,13,14,15,16,17,18,19,20,21], OKRAJ=[7,20,21], TYD_MES=4.33;
const KONEC={OP:22,ZV:20};
// hranice bloků křesla podle režimu (okrajová 7–8 vždy, 20–22 jen Old Place)
function hranice(rezim,prov){
  // '3h+4h+5h' (Keksa 4. 12. 2026): bez pevné mřížky – volný čas křesla se skládá ze 3h, 4h a 5h rezervací, hranice po hodinách
  const zaklad={'3h+4h+5h':[8,9,10,11,12,13,14,15,16,17,18,19,20],'4h':[8,12,16,20],'3h':[8,11,14,17,20],'8–15 + 15–20':[8,15,20],'9–15 + 15–20':[8,9,15,20],'8–13 + 13–20':[8,13,20]}[rezim];
  if(!zaklad)return null;
  return [7,...zaklad,...(KONEC[prov]===22?[22]:[])];
}
// účastník rozdělování z odpovědi dotazníku: cíl hodin (varianta podle preferované délky), délka rezervace, úroveň přání po hodinách
function ucastnik(o,prov){
  // 6h blok na prvním místě = dva 3h bloky za sebou (Keksa 4. 12. 2026): počítá se ve 3h rezervacích a den smí mít až 6 hodin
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
// kolik hodin z volného úseku délky L jde obsadit rezervacemi 3, 4 a 5 h (1 a 2 h nic, od 3 h vše)
const kryti=L=>L<3?0:L;
// rozložení volného úseku a–b na rezervace: 5 h jako jedna 5h rezervace, jinak 3h a 4h (co nejvíc 4h); úsek pod 3 h zůstane vcelku
function dlazba(a,b){const c=kryti(b-a),o=[];if(!c||c===5)return [[a,b]];let n4=Math.floor(c/4);while((c-4*n4)%3)n4--;let x=a;
  for(let i=0;i<n4;i++){o.push([x,x+4]);x+=4}for(let i=0;i<(c-4*n4)/3;i++){o.push([x,x+3]);x+=3}if(x<b)o.push([x,b]);return o}
g.KV={kryti,dlazba,DK,HODINY,TYD_MES,hranice,ucastnik};
})(window);

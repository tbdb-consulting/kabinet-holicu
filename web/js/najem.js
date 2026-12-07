/* Majitel → Nájem a ceník: živá tabulka nájmu (dnes / dohodnuto / nově za cenu hodiny rezervace) s filtry, řazením a nápovědami
   + záložka „Jak vznikl ceník“ (postup, ceník, výhradní křesla, kontrola cíle, pravidla).
   Panel „Zkusit jinak“ mění cenu hodiny a cíl jen dočasně (nic neukládá); trvale se to mění v Nastavení.
   K3 (Keksa 5. 12. 2026): jedna pevná cena hodiny rezervace křesla – pásma, varianty ceníku a přechodný strop jsou smazané.
   Používá globální D, REAL, spoctiDopad(), cenaSmeny(), BLOK_PODIL, L(), esc() z index.html. Data jen po přihlášení (Tom, admin). */
const NJ={sub:'tab',over:{},F:{},SORT:{k:null,dir:-1},smer:'',bezNul:false,malo:false,R:[],X:null};
if((decodeURIComponent(location.hash.slice(1)).split('/')[2]||'')==='cenik')NJ.sub='cenik';   // odkaz #majitel/najem/cenik otevře rovnou Jak vznikl ceník
const njC=n=>n==null||isNaN(n)?'–':Math.round(n).toLocaleString('cs-CZ');
const njPr=(a,b)=>b>0?Math.round(100*(a/b-1)):null;
const njZm=(a,b)=>{const d=a-b;if(Math.abs(d)<1)return '<span class="mala">±0</span>';const p=njPr(a,b);return `<span class="${d>0?'nj-up':'nj-dn'}">${d>0?'+':'−'}${njC(Math.abs(d))}${p!=null?` <span class="mala">(${d>0?'+':'−'}${Math.abs(p)} %)</span>`:''}</span>`};
const njT=t=>` data-njtip="${esc(t)}"`;
const NJ_PUV={'stejný':'každý měsíc stejná částka','kolísá':'průměr měsíců, které se liší','jen průměr':'měsíce neuvedené nebo 0, platí uvedený průměr','neplatí':'všechny měsíce 0 Kč'};
const NJ_KROKY={dg:[100,1000],h:[1,10],d:[100,1000],dh:[1,10,100],n:[100,1000],np:[1,10]};
const NJ_JED={dg:' Kč',np:' %',d:' Kč',n:' Kč',dh:' Kč/h',h:' h'};
const NJ_COL=[
 {k:'i',n:'#',tip:'Pořadí podle změny nájmu proti dnešku (od největšího zdražení).'},
 {k:'j',n:'Holič',l:1,t:'txt',s:1,tip:'Jméno holiče. Do pole „hledat“ stačí napsat část jména.'},
 {k:'p',n:'Provozovna',l:1,t:'sel',s:1,opt:['Old Place','Zverimex'],tip:'Kde holič stříhá. U holičů z obou provozoven ta, kde má víc rezervací.'},
 {k:'h',n:'Hodin<br>měsíčně',t:'od',s:1,tip:'Průměr odstříhaných hodin za měsíc podle Reservanta (období dotazníku, včetně víkendů). Z těchto hodin se počítá nový nájem.'},
 {k:'d',n:'Dnes',t:'od',s:1,tip:'Kolik holič platí dnes měsíčně podle dotazníku (průměr uvedených měsíců). Odkud přesně je částka, ukazuje sloupec Původ.'},
 {k:'o',n:'Původ<br>dnešního nájmu',l:1,t:'sel',s:1,opt:Object.keys(NJ_PUV),tip:'Jak spolehlivá je dnešní částka: stejný = každý měsíc stejně; kolísá = průměr různých měsíců; jen průměr = měsíce chybí nebo jsou 0, bere se uvedený průměr; neplatí = 0 Kč.'},
 {k:'dh',n:'Dnes<br>Kč/h',t:'od',s:1,tip:'Dnešní nájem ÷ odstříhané hodiny – kolik holič dnes skutečně platí za hodinu křesla.'},
 {k:'dg',n:'Dohodnuto<br>4. 12.',t:'od',s:1,tip:'Měsíční platba podle posledního rozhodnutí ze schůzky s Tomem (databáze): paušál výhradního křesla, nebo povinné rezervace × cena hodiny, nahoru na desetikoruny. Prázdné = holič rozhodnutí nemá.'},
 {k:'n',n:'Nově',t:'od',s:1,tip:'Nový nájem: stejné hodiny jako dosud × cena hodiny rezervace křesla (i o víkendu a v okrajových časech). U výhradního křesla jeho paušál.'},
 {k:'np',n:'Změna proti<br>dnešku (%)',t:'od',s:1,tip:'Nový nájem minus dnešní nájem, v Kč a v %. Červeně zdražení, zeleně zlevnění. Filtr od–do se zadává v %.'}];

function njSpocti(){
  const o=NJ.over,save=D;if(Object.keys(o).length)D={...D,...o};
  try{return spoctiDopad()}finally{D=save}
}
function njRadky(X){
  const R=X.radky.filter(x=>x.h.dnesDot!=null).map(x=>{const h=x.h,d=+h.dnesDot||0,n=x.novN;
    const mv=Object.values(h.najMes||{}).filter(v=>v!=null).map(Number);
    const o=d===0?'neplatí':(h.jenPrumer||!mv.length)?'jen průměr':new Set(mv).size>1?'kolísá':'stejný',hh=Math.round(h.hod*10)/10;
    return {dg:h.rozh&&h.rozh.castka_mesic!=null?+h.rozh.castka_mesic:null,j:h.j,p:h.prov==='ZV'?'Zverimex':'Old Place',h:Math.round(h.hod),d,o,n,v:x.v,
      dh:hh>0&&d>0?d/hh:null,np:njPr(n,d),hh}});
  R.sort((a,b)=>(b.n-b.d)-(a.n-a.d)).forEach((x,i)=>x.i=i+1);
  return R;
}

function vNajem(){
  if(!REAL)return `<div class="karta"><h2>Nájem a ceník</h2><p class="mala">Tabulku nájmu a výpočet ceníku vidí jen Tom a admin: klikněte nahoře na „Načíst data z dotazníku“ (s přihlášením).</p></div>`;
  setTimeout(njKresli,0);
  return `<div class="karta nj"><h2>Nájem a ceník <span class="mala">(jen Tom a admin · Reservanto ${esc(REAL.obdobi)})</span></h2>
  <div class="nj-sub"><button type="button" data-njsub="tab" class="${NJ.sub==='tab'?'on':''}"${njT('Co platí každý holič dnes, co má dohodnuto a co vyjde nově za cenu hodiny rezervace. Filtry, řazení a součty.')}>Tabulka nájmu</button>
  <button type="button" data-njsub="cenik" class="${NJ.sub==='cenik'?'on':''}"${njT('Cena hodiny rezervace křesla: postup kontrolního výpočtu, ceník, výhradní křesla, kontrola cíle a pravidla.')}>Jak vznikl ceník</button></div>
  <div id="njZkus"></div><div id="njObsah"></div></div><div id="njTip"></div><div id="njPop"></div>`;
}

function njZkus(){
  const o=NJ.over,v=k=>o[k]??D[k],zm=Object.keys(o).length;
  return `<div class="nj-zkus"><b${njT('Dočasně změní výpočet jen tady, aby šlo vidět, co by se stalo. Nic se neukládá – trvale se cena mění v Nastavení.')}>Zkusit jinak</b>
  <label${njT('Cena jedné hodiny na sdíleném křesle. Stejná v obou provozovnách a v každém čase.')}>cena hodiny <input type="number" data-njo="blokPevna" value="${esc(v('blokPevna')??'')}" step="1" min="1" max="500"> Kč</label>
  <label${njT('O kolik víc má majitel vybrat proti dnešnímu nájmu (dotazník). Jen pro kontrolu – cenu hodiny nemění.')}>cíl +<input type="number" data-njo="prijem" value="${esc(v('prijem'))}" step="1" min="0" max="100"> %</label>
  ${zm?`<button type="button" class="tl mal" data-njreset${njT('Vrátí hodnoty uložené v Nastavení.')}>vrátit uložené</button> <span class="nj-pozor">zkouška – neuloženo</span>`:''}
  <a class="mala" href="#majitel/nastaveni"${njT('Trvalé nastavení ceny (uloží se pro všechny).')}>Nastavení ceny →</a></div>`;
}

function njKresli(){
  const el=document.getElementById('njObsah');if(!el)return;
  NJ.X=njSpocti();NJ.R=njRadky(NJ.X);
  document.getElementById('njZkus').innerHTML=njZkus();
  if(NJ.sub==='cenik'){el.innerHTML=njCenik(NJ.X);return}
  el.innerHTML=`<div class="dlazdice" id="njDl"></div>
  <div class="nj-rf"><label${njT('Jen holiči, kterým se nájem zvýší, nebo jen ti, kterým se sníží.')}>Nově: <select data-njq="smer"><option value="">všichni</option><option value="up"${NJ.smer==='up'?' selected':''}>zdraží</option><option value="dn"${NJ.smer==='dn'?' selected':''}>zlevní</option></select></label>
  <label${njT('Skryje holiče, kteří dnes nájem neplatí – nedá se u nich spočítat změna v %.')}><input type="checkbox" data-njq="bezNul"${NJ.bezNul?' checked':''}> skrýt holiče, kteří dnes neplatí</label>
  <label${njT('Skryje holiče pod 20 hodin měsíčně – jejich dnešní nájem s hodinami skoro nesouvisí.')}><input type="checkbox" data-njq="malo"${NJ.malo?' checked':''}> skrýt holiče pod 20 h měsíčně</label>
  <button type="button" class="tl mal" data-njzrus${njT('Vyprázdní filtry a vrátí původní pořadí. Panel Zkusit jinak nechá.')}>Zrušit filtry a řazení</button>
  <span${njT('Kolik holičů po filtrech zbývá. Řádek Celkem sčítá jen je.')}>Zobrazeno <b id="njPoc"></b></span></div>
  <div style="overflow-x:auto"><table class="nj-t"><thead id="njTh"></thead><tbody id="njTb"></tbody></table></div>
  <p class="mala">Klik na záhlaví řadí od největšího, další klik obráceně, třetí zruší řazení. Pole od–do: po kliknutí se ukážou tlačítka −/+, hodnotu lze i napsat; šipky ↑ ↓ a kolečko myši posunou o malý krok (se Shiftem o velký), Esc filtr zruší.
  Holiči, kteří v dotazníku neuvedli dnešní nájem, v tabulce nejsou. Výhradní křesla mají nově paušál výhradního křesla.</p>`;
  njHlava();njTabulka();
}
function njHlava(){
  const F=NJ.F,S=NJ.SORT;
  document.getElementById('njTh').innerHTML=`<tr>${NJ_COL.map(x=>`<th class="${x.l?'l ':'r '}${x.s?'nj-sort':''}" data-njk="${x.k}"${njT(x.tip+(x.s?' Klik = řadit.':''))}><span class="nj-hn">${x.n}</span>${S.k===x.k?`<span class="nj-sm">${S.dir<0?'▼':'▲'}</span>`:''}</th>`).join('')}</tr>
  <tr class="nj-flt">${NJ_COL.map(x=>x.t==='od'?`<th>${['od','do'].map(m=>`<label class="nj-od"${njT(m==='od'?'Jen hodnoty od tohoto čísla výš. Klikněte do pole – ukážou se tlačítka −/+.':'Jen hodnoty do tohoto čísla. Klikněte do pole – ukážou se tlačítka −/+.')}>${m}<input class="nj-num${F[x.k]?.[m]?' akt':''}" data-f="${x.k}" data-m="${m}" placeholder="${m==='od'?'min':'max'}" inputmode="decimal" autocomplete="off" value="${esc(F[x.k]?.[m]??'')}"></label>`).join('')}</th>`
   :x.t==='txt'?`<th class="l"><input class="nj-txt" data-f="${x.k}" data-m="txt" placeholder="hledat" value="${esc(F[x.k]?.txt??'')}"></th>`
   :x.t==='sel'?`<th class="l"><select data-f="${x.k}" data-m="sel"><option value="">vše</option>${x.opt.map(o=>`<option${F[x.k]?.sel===o?' selected':''}>${o}</option>`).join('')}</select></th>`:'<th></th>').join('')}</tr>`;
}
const njNum=v=>{const x=parseFloat(String(v??'').replace(',','.').replace(/[\s ]/g,'').replace('−','-'));return isNaN(x)?null:x};
function njTabulka(){
  const R=NJ.R,X=NJ.X;
  const T=f=>R.reduce((a,x)=>a+f(x),0),tD=T(x=>x.d),tN=T(x=>x.n);
  const rzL=REAL.rozhL||[],rzS=rzL.reduce((a,r)=>a+(+r.castka_mesic||0),0),rzN=rzL.length,rzD=rzL.reduce((a,r)=>a+(+r.dnes_mesic||0),0),rzC=rzD*(1+(+(NJ.over.prijem??D.prijem)||0)/100);
  const dl=document.getElementById('njDl');
  if(dl)dl.innerHTML=`<div${njT('Součet dnešních nájmů holičů v tabulce (podle dotazníku).')}><b>${njC(tD)} Kč</b><span>majitel vybírá dnes</span></div>
   <div${njT(`Kolik majitel vybere, když holiči odstříhají stejné hodiny jako dosud za cenu hodiny rezervace ${njC(X.cenaBloku)} Kč. Cíl pro kontrolu: dnešek + ${NJ.over.prijem??D.prijem} %.`)}><b>${njC(tN)} Kč (${tN>=tD?'+':'−'}${Math.abs(njPr(tN,tD))} %)</b><span>nově za stejné hodiny</span></div>
   <div${njT('Součet měsíčních plateb podle posledních rozhodnutí všech holičů (i těch, kteří v tabulce nejsou). V závorce rozdíl proti cíli: dnešek + cíl % z Nastavení.')}><b>${njC(rzS)} Kč${rzC?` (${rzS>=rzC?'+':'−'}${njC(Math.abs(rzS-rzC))})`:''}</b><span>podle rozhodnutí, ${rzN} holičů</span></div>`;
  const F=NJ.F;
  let V=R.filter(x=>{
    if(NJ.smer==='up'&&!(x.n>x.d))return false;if(NJ.smer==='dn'&&!(x.n<x.d))return false;
    if(NJ.bezNul&&!(x.d>0))return false;if(NJ.malo&&x.h<20)return false;
    for(const [k,f] of Object.entries(F)){const v=x[k];
      if(f.txt&&!String(v).toLowerCase().includes(f.txt.toLowerCase()))return false;
      if(f.sel&&v!==f.sel)return false;
      if(NJ_KROKY[k]){const od=njNum(f.od),dd=njNum(f.do);if((od!=null||dd!=null)&&(v==null||(od!=null&&v<od)||(dd!=null&&v>dd)))return false}}
    return true});
  const S=NJ.SORT;
  if(S.k){const k=S.k;V.sort((a,b)=>{const x=a[k],y=b[k];if(x==null&&y==null)return 0;if(x==null)return 1;if(y==null)return -1;return (typeof x==='string'?x.localeCompare(y,'cs'):x-y)*S.dir})}
  const kh=(k,h)=>h>0?njC(k/h):'–';
  let o='';V.forEach(x=>{o+=`<tr><td class="mala">${x.i}</td><td class="l">${esc(x.j)}${x.v?` <span class="stitek pev">${esc(x.v)}</span>`:''}</td><td class="l">${x.p}</td><td class="r">${x.h}</td>
   <td class="r">${njC(x.d)}</td><td class="l mala"${njT(NJ_PUV[x.o])}>${x.o}</td><td class="r">${kh(x.d,x.hh)}</td><td class="r"><b>${x.dg==null?'–':njC(x.dg)}</b></td><td class="r"><b>${njC(x.n)}</b></td><td class="r">${njZm(x.n,x.d)}</td></tr>`});
  const Su=f=>V.reduce((a,x)=>a+f(x),0),sD=Su(x=>x.d),sN=Su(x=>x.n),sH=Su(x=>x.h),sHD=Su(x=>x.d>0?x.hh:0);
  o+=`<tr class="soucet"><td></td><td class="l" style="white-space:nowrap"${njT('Součty a průměry jen za zobrazené holiče; Kč/h vážené hodinami.')}><b>Celkem zobrazených</b></td><td></td><td class="r">${njC(sH)}</td><td class="r"><b>${njC(sD)}</b></td><td></td><td class="r">${kh(sD,sHD)}</td><td class="r"><b>${njC(Su(x=>x.dg||0))}</b></td>
   <td class="r"><b>${njC(sN)}</b></td><td class="r">${njZm(sN,sD)}</td></tr>`;
  document.getElementById('njTb').innerHTML=(V.length?'':`<tr><td colspan="${NJ_COL.length}" class="l mala">Filtrům neodpovídá žádný holič.</td></tr>`)+o;
  document.getElementById('njPoc').textContent=V.length+' z '+R.length;
}

/* --- Jak vznikl ceník --- */
// cena hodiny rezervace křesla (Keksa 4. a 5. 12. 2026): kontrolní dopočet ceny, ceník, výhradní křesla a kontrola cíle
function njCenikG(X,v){
  const n10=x=>Math.ceil(Math.round(x*100)/1000)*10,c=X.cenaBloku,pr=+v('prijem')||0,podil=BLOK_PODIL;
  const vk=vyhrUseky(),vB=vyhrBez(),vH=vk.reduce((s,k)=>s+k.hod,0)+vB.reduce((s,r)=>s+(+r.hodin_tyden||0),0),dnesV=(X.cilB+X.pausal)/(1+pr/100);
  const kapT=D.kresla.length*60-vH,pv=X.pausal>0;
  return `<div class="nj-cen">
  <h3>1. Postup krok za krokem</h3><ol class="nj-kroky">
  <li${njT('Součet dnešních nájmů všech holičů podle dotazníku (průměr uvedených měsíců), včetně holičů s výhradním křeslem.')}><b>Dnes holiči platí</b> dohromady <b>${njC(dnesV)} Kč</b> měsíčně. Cíl je o ${pr} % víc: <b>${njC(X.cilB+X.pausal)} Kč</b>.</li>
  <li${njT('Holič s výhradním křeslem platí pevnou částku za své hodiny bez ohledu na to, kolik jich odstříhá. Cena se počítá poměrně z ceny výhradního křesla v Nastavení.')}><b>Odečtou se paušály výhradních křesel</b>${pv?` (${new Set(vk.map(k=>k.holic)).size+vB.length} holičů, ${vH} h týdně): − ${njC(X.pausal)} Kč`:': žádné'}. Zbývá vybrat <b>${njC(X.cilB)} Kč</b> ze sdílených hodin.</li>
  <li${njT('Všední dny 8–20 = 12 h × 5 dní = 60 h týdně na křeslo. Fixní hodiny se odečtou, měsíc = 4,33 týdne.')}><b>Sdílená kapacita</b>: ${D.kresla.length} křesel × 60 h − ${vH} fixních h = ${njC(kapT)} h týdně × 4,33 = <b>${njC(X.kapS)} h měsíčně</b>.</li>
  <li${njT('Počítá se s tím, že si holiči zarezervují jen část sdílených hodin. Podíl je pevně 60 %.')}><b>Zarezervuje se ${podil} %</b> sdílené kapacity = <b>${njC(X.blokH)} h měsíčně</b>.</li>
  <li${njT('Zaokrouhluje se nahoru na celé koruny, platby (rezervace, nájmy, paušály) nahoru na desetikoruny.')}>Dopočtem na cíl by cena hodiny vyšla ${njC(X.cilB)} Kč ÷ ${njC(X.blokH)} h = ${njC(X.cenaBlokuVyp)} Kč, <b>cena je ale stanovená pevně: ${c} Kč</b> (Nastavení → Cena hodiny rezervace křesla). Stejná pro každou hodinu v obou provozovnách.</li></ol>
  <h3>2. Ceník</h3>
  <table class="nj-pas"><tr><th class="l">Co</th><th class="r">Kč</th></tr>
  <tr><td class="l">Hodina rezervace</td><td class="r"><b>${c}</b></td></tr>
  <tr><td class="l">3hodinová rezervace</td><td class="r">${njC(n10(3*c))}</td></tr>
  <tr><td class="l">4hodinová rezervace</td><td class="r">${njC(n10(4*c))}</td></tr>
  <tr><td class="l">Víkend a okrajové časy 7–8 a 20–22 za hodinu</td><td class="r">${c}</td></tr></table>
  <h3>3. Výhradní křesla</h3>
  ${vk.length||vB.length?`<table class="nj-pas"><tr><th class="l">Křeslo</th><th class="l">Holič a časy</th><th class="r">h týdně</th><th class="r"${njT('Cena výhradního křesla × fixní hodiny ÷ hodiny, za které cena platí (Nastavení), nahoru na desetikoruny.')}>Paušál Kč/měs.</th></tr>
   ${vk.map(k=>`<tr><td class="l"><b>${esc(k.kod)}</b> ${esc(k.nazev||'')}</td><td class="l">${esc(k.holic)}: ${esc(casText(k.cas))}</td><td class="r">${k.hod}</td><td class="r">${njC(n10(k.najem))}</td></tr>`).join('')}${vB.map(r=>`<tr><td class="l">neurčeno</td><td class="l">${esc(r.j)}: křeslo a časy zatím neurčené</td><td class="r">${njC(+r.hodin_tyden)}</td><td class="r">${njC(+r.pausal)}</td></tr>`).join('')}</table>`:'<p class="mala">Žádné výhradní křeslo.</p>'}
  <h3>4. Kontrola cíle</h3>
  <table class="nj-pas"><tr><td class="l">Cíl: dnes + ${pr} %</td><td class="r"><b>${njC(X.cilB+X.pausal)} Kč</b></td></tr>
  <tr><td class="l">Paušály výhradních křesel</td><td class="r">${njC(X.pausal)} Kč</td></tr>
  <tr><td class="l">${njC(X.blokH)} zarezervovaných h × ${c} Kč</td><td class="r">${njC(X.blokH*c)} Kč</td></tr>
  <tr class="soucet"><td class="l"${njT('Cena hodiny je stanovená pevně, proto se celkem liší od cíle.')}><b>Celkem při ${podil} % rezervací</b></td><td class="r"><b>${njC(X.pausal+X.blokH*c)} Kč</b></td></tr>
  <tr><td class="l"${njT('Kladné číslo = majitel vybere víc než cíl.')}>Rozdíl proti cíli</td><td class="r">${(X.pausal+X.blokH*c-X.cilB-X.pausal)>=0?'+':'−'}${njC(Math.abs(X.pausal+X.blokH*c-X.cilB-X.pausal))} Kč</td></tr></table>
  <p class="mala">Když si holiči zarezervují víc než ${podil} % sdílených hodin, majitel vybere víc, když méně, vybere méně. Kolik kdo zaplatí za přidělené rezervace křesla, je v záložce <a href="#majitel/holici/vsichni">Holiči a křesla</a>; tabulka nájmu tady počítá se stejnými hodinami, jaké holiči odstříhali v Reservantu.</p>
  <h3>5. Pravidla</h3><ul class="nj-prav">
  <li><b>Zaokrouhlení</b>: cena hodiny nahoru na celé koruny, rezervace, nájmy a paušály nahoru na desetikoruny.</li>
  <li><b>Zverimex po 20 h</b> zavřeno – večerní hodiny holičů Zverimexu se počítají v Old Place.</li></ul></div>`;
}
function njCenik(X){
  const o=NJ.over;return njCenikG(X,k=>o[k]??D[k]);
}

/* --- události (jednou) --- */
(function(){
  let hotovo=false;
  const ukazPop=inp=>{const P=document.getElementById('njPop');if(!P)return;const k=inp.dataset.f,K=NJ_KROKY[k];
    P.innerHTML=`<span class="tit">${inp.dataset.m}${NJ_JED[k]||''}</span>`+K.slice().reverse().map(s=>`<button type="button" class="minus" data-d="${-s}">−${njC(s)}</button>`).join('')+K.map(s=>`<button type="button" class="plus" data-d="${s}">+${njC(s)}</button>`).join('')+`<button type="button" class="x" data-x="1" title="bez omezení">✕</button>`;
    P._inp=inp;P.style.display='flex';const r=inp.getBoundingClientRect(),l=r.left+scrollX;P.style.top=(r.bottom+scrollY+3)+'px';P.style.left=l+'px';
    const w=P.offsetWidth;if(l+w>document.documentElement.clientWidth-4)P.style.left=Math.max(4,r.right+scrollX-w)+'px'};
  const posun=(inp,d)=>{const k=inp.dataset.f,m=inp.dataset.m,f=NJ.F[k]||(NJ.F[k]={});let v=njNum(inp.value);
    if(v==null){const vs=NJ.R.map(x=>x[k]).filter(x=>x!=null),z=NJ_KROKY[k][0];v=m==='od'?Math.floor(Math.min(...vs)/z)*z:Math.ceil(Math.max(...vs)/z)*z;if(Math.abs(d)===z)v-=d}
    v=Math.round((v+d)*100)/100;inp.value=String(v);f[m]=inp.value;inp.classList.add('akt');njTabulka()};
  const smaz=inp=>{const f=NJ.F[inp.dataset.f]||{};delete f[inp.dataset.m];inp.value='';inp.classList.remove('akt');njTabulka()};
  const skryjPop=()=>{const P=document.getElementById('njPop');if(P)P.style.display='none'};
  document.addEventListener('click',e=>{
    const t=e.target;
    const sub=t.closest('[data-njsub]');if(sub){NJ.sub=sub.dataset.njsub;document.querySelectorAll('[data-njsub]').forEach(b=>b.classList.toggle('on',b===sub));njKresli();return}
    if(t.closest('[data-njreset]')){NJ.over={};njKresli();return}
    if(t.closest('[data-njzrus]')){NJ.F={};NJ.SORT={k:null,dir:-1};NJ.smer='';NJ.bezNul=NJ.malo=false;skryjPop();njKresli();return}
    const th=t.closest('th.nj-sort');if(th){const k=th.dataset.njk,S=NJ.SORT;if(S.k!==k)NJ.SORT={k,dir:-1};else if(S.dir<0)S.dir=1;else NJ.SORT={k:null,dir:-1};njHlava();njTabulka();return}
    const pb=t.closest('#njPop button');if(pb){const P=document.getElementById('njPop');if(P._inp){if(pb.dataset.x)smaz(P._inp);else posun(P._inp,+pb.dataset.d)}}});
  document.addEventListener('mousedown',e=>{if(e.target.closest('#njPop'))e.preventDefault()});
  document.addEventListener('focusin',e=>{if(e.target.classList?.contains('nj-num'))ukazPop(e.target)});
  document.addEventListener('focusout',e=>{if(e.target.classList?.contains('nj-num'))setTimeout(()=>{const a=document.activeElement;if(!a?.classList?.contains('nj-num'))skryjPop()},0)});
  document.addEventListener('keydown',e=>{const t=e.target;if(!t.classList?.contains('nj-num'))return;const K=NJ_KROKY[t.dataset.f];
    if(e.key==='ArrowUp'||e.key==='ArrowDown'){e.preventDefault();posun(t,(e.key==='ArrowUp'?1:-1)*(e.shiftKey?K[K.length-1]:K[0]))}else if(e.key==='Escape')smaz(t);else if(e.key==='Enter')t.blur()});
  document.addEventListener('wheel',e=>{const t=e.target;if(!t.classList?.contains('nj-num'))return;e.preventDefault();if(document.activeElement!==t)t.focus();const K=NJ_KROKY[t.dataset.f];posun(t,(e.deltaY<0?1:-1)*(e.shiftKey?K[K.length-1]:K[0]))},{passive:false});
  const zmena=e=>{const t=e.target;
    if(t.dataset?.njo!=null){const k=t.dataset.njo,v=t.type==='number'||t.type==='range'?+t.value:t.value;if(String(v)===String(D[k]))delete NJ.over[k];else NJ.over[k]=v;
      if(e.type==='input'&&t.type==='range'){const b=t.parentNode.querySelector('b');if(b)b.textContent=t.value+' %'}
      if(e.type==='change'||t.type==='range'){clearTimeout(zmena.t);zmena.t=setTimeout(njKresli,t.type==='range'?60:0)}return}
    if(t.dataset?.njq){NJ[t.dataset.njq]=t.type==='checkbox'?t.checked:t.value;njTabulka();return}
    if(t.dataset?.f&&t.closest('#njTh')){const f=NJ.F[t.dataset.f]||(NJ.F[t.dataset.f]={});if(t.tagName==='SELECT')f.sel=t.value;else f[t.dataset.m]=t.value.trim();t.classList.toggle('akt',!!t.value.trim());njTabulka()}};
  document.addEventListener('input',e=>{if(e.target.tagName!=='SELECT')zmena(e)});document.addEventListener('change',e=>{if(e.target.tagName==='SELECT'||e.target.type==='checkbox'||e.target.type==='number')zmena(e)});
  // nápovědy
  let akt=null;const tip=()=>document.getElementById('njTip');
  const ukaz=el=>{const T=tip();if(!T)return;akt=el;T.textContent=el.dataset.njtip;T.style.display='block';const r=el.getBoundingClientRect(),w=T.offsetWidth,vw=document.documentElement.clientWidth;
    let l=r.left+scrollX;if(l+w>vw-6)l=Math.max(6,vw-6-w);let tp=r.bottom+scrollY+6;if(r.bottom+T.offsetHeight+10>innerHeight&&r.top>T.offsetHeight+10)tp=r.top+scrollY-T.offsetHeight-6;T.style.left=l+'px';T.style.top=tp+'px'};
  const skryj=()=>{akt=null;const T=tip();if(T)T.style.display='none'};
  document.addEventListener('mouseover',e=>{const el=e.target.closest('[data-njtip]');if(el===akt)return;if(!el)return skryj();ukaz(el)});
  addEventListener('scroll',skryj,{passive:true});
  document.addEventListener('touchstart',e=>{const el=e.target.closest('[data-njtip]');if(el&&el!==akt)ukaz(el);else if(!el)skryj()},{passive:true});
})();

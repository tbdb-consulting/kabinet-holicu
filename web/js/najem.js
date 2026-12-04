/* Majitel → Nájem a ceník (Keksa 2. 12. 2026): živá tabulka nájmu (dnes / plný ceník / přechod se stropem) s filtry,
   řazením a nápovědami + záložka „Jak vznikl ceník“ (postup, mapa týdne, tabulka pásem, kontrola cíle, pravidla).
   Panel „Zkusit jinak“ mění cíl, rozmezí cen, víkend a strop jen dočasně (nic neukládá); trvale se to mění v Nastavení.
   Používá globální D, REAL, spoctiDopad(), mapyCen(), zakPlneni(), L(), esc() z index.html. Data jen po přihlášení (Tom, admin). */
const NJ={sub:'tab',over:{},dolu:true,F:{},SORT:{k:null,dir:-1},smer:'',jenSt:false,bezNul:false,malo:false,R:[],X:null};
if((decodeURIComponent(location.hash.slice(1)).split('/')[2]||'')==='cenik')NJ.sub='cenik';   // odkaz #majitel/najem/cenik otevře rovnou Jak vznikl ceník
const njC=n=>n==null||isNaN(n)?'–':Math.round(n).toLocaleString('cs-CZ');
const njPr=(a,b)=>b>0?Math.round(100*(a/b-1)):null;
const njZm=(a,b)=>{const d=a-b;if(Math.abs(d)<1)return '<span class="mala">±0</span>';const p=njPr(a,b);return `<span class="${d>0?'nj-up':'nj-dn'}">${d>0?'+':'−'}${njC(Math.abs(d))}${p!=null?` <span class="mala">(${d>0?'+':'−'}${Math.abs(p)} %)</span>`:''}</span>`};
const njT=t=>` data-njtip="${esc(t)}"`;
const NJ_PUV={'stejný':'každý měsíc stejná částka','kolísá':'průměr měsíců, které se liší','jen průměr':'měsíce neuvedené nebo 0, platí uvedený průměr','neplatí':'všechny měsíce 0 Kč'};
const NJ_KROKY={dg:[100,1000],h:[1,10],pp:[1,10],d:[100,1000],dh:[1,10,100],n:[100,1000],np:[1,10],st:[100,1000],sh:[1,10,100],sp:[1,10],ss:[100,1000]};
const NJ_JED={dg:' Kč',pp:' %',np:' %',sp:' %',d:' Kč',n:' Kč',st:' Kč',ss:' Kč',dh:' Kč/h',sh:' Kč/h',h:' h'};
const NJ_COL=[
 {k:'i',n:'#',tip:'Pořadí podle změny nájmu po plném ceníku (od největšího zdražení).'},
 {k:'j',n:'Holič',l:1,t:'txt',s:1,tip:'Jméno holiče. Do pole „hledat“ stačí napsat část jména.'},
 {k:'p',n:'Provozovna',l:1,t:'sel',s:1,opt:['Old Place','Zverimex'],tip:'Kde holič stříhá. U holičů z obou provozoven ta, kde má víc rezervací.'},
 {k:'h',n:'Hodin<br>měsíčně',t:'od',s:1,tip:'Průměr odstříhaných hodin za měsíc podle Reservanta (období dotazníku, včetně víkendů). Z těchto hodin se počítá nový nájem.'},
 {k:'pp',n:'V 1. a 2.<br>pásmu (%)',t:'od',s:1,tip:'Kolik procent odstříhaných hodin padá do dvou nejdražších pásem. Vysoký podíl = holič stříhá hlavně v oblíbených časech, proto mu nový ceník nájem zvedá víc. V řádku Celkem vážený průměr podle hodin.'},
 {k:'d',n:'Dnes',t:'od',s:1,tip:'Kolik holič platí dnes měsíčně podle dotazníku (průměr uvedených měsíců). Odkud přesně je částka, ukazuje sloupec Původ.'},
 {k:'o',n:'Původ<br>dnešního nájmu',l:1,t:'sel',s:1,opt:Object.keys(NJ_PUV),tip:'Jak spolehlivá je dnešní částka: stejný = každý měsíc stejně; kolísá = průměr různých měsíců; jen průměr = měsíce chybí nebo jsou 0, bere se uvedený průměr; neplatí = 0 Kč.'},
 {k:'dh',n:'Dnes<br>Kč/h',t:'od',s:1,tip:'Dnešní nájem ÷ odstříhané hodiny – kolik holič dnes skutečně platí za hodinu křesla.'},
 {k:'dg',n:'Dohodnuto<br>4. 12.',t:'od',s:1,tip:'Měsíční platba podle posledního rozhodnutí ze schůzky s Tomem (databáze): paušál výhradního křesla, nebo povinné směny × cena hodiny, nahoru na desetikoruny. Prázdné = holič rozhodnutí nemá.'},
 {k:'n',n:'Plný ceník',t:'od',s:1,tip:'Nájem po přechodu: stejné hodiny jako dosud × ceny hodin podle ceníku (víkend za víkendovou sazbu). U výhradního křesla jeho cena.'},
 {k:'np',n:'Změna proti<br>dnešku (%)',t:'od',s:1,tip:'Plný ceník minus dnešní nájem, v Kč a v %. Červeně zdražení, zeleně zlevnění. Filtr od–do se zadává v %.'},
 {k:'st',n:'Se stropem',t:'od',s:1,tip:'Nájem v přechodném období: plný ceník, ale změna proti dnešku je omezená stropem. Žlutě = strop částku upravil.'},
 {k:'sh',n:'Se stropem<br>Kč/h',t:'od',s:1,tip:'Nájem se stropem ÷ odstříhané hodiny.'},
 {k:'sp',n:'Změna proti<br>dnešku (%)',t:'od',s:1,tip:'Nájem se stropem minus dnešní nájem, v Kč a v %. Nepřekročí strop. Filtr od–do se zadává v %.'},
 {k:'ss',n:'Se stropem proti<br>plnému ceníku (Kč)',t:'od',s:1,tip:'O kolik holič v přechodu platí méně (−) nebo víc (+), než by platil podle plného ceníku. Součet = o kolik majitel v přechodu vybere jinak.'}];

function njSpocti(){
  const o=NJ.over,save=D;if(Object.keys(o).length)D={...D,...o};
  try{return spoctiDopad()}finally{D=save}
}
const njKlic=(prov,q)=>q.den<=5?(q.zv20?'OP':prov)+'-'+(q.den-1)+'-'+q.x:'vikend';
function njRadky(X){
  const s=Math.max(0,+(NJ.over.strop??D.strop)||0)/100;
  const R=X.radky.filter(x=>x.h.dnesDot!=null).map(x=>{const h=x.h,d=+h.dnesDot||0,n=x.novN;
    let t=0,p12=0;(x.pol||[]).forEach(q=>{t+=q.h;if(q.den<=5&&X.pasmo[njKlic(h.prov,q)]<=2)p12+=q.h});
    const mv=Object.values(h.najMes||{}).filter(v=>v!=null).map(Number);
    const o=d===0?'neplatí':(h.jenPrumer||!mv.length)?'jen průměr':new Set(mv).size>1?'kolísá':'stejný';
    const st=x.v||!(d>0)?n:Math.min(d*(1+s),NJ.dolu?Math.max(d*(1-s),n):n),hh=Math.round(h.hod*10)/10;
    return {dg:h.rozh&&h.rozh.castka_mesic!=null?+h.rozh.castka_mesic:null,j:h.j,p:h.prov==='ZV'?'Zverimex':'Old Place',h:Math.round(h.hod),pp:x.v||!t?null:Math.round(100*p12/t),d,o,n,st,v:x.v,
      dh:hh>0&&d>0?d/hh:null,sh:hh>0?st/hh:null,np:njPr(n,d),sp:njPr(st,d),ss:st-n,u:Math.abs(st-n)>=1,hh}});
  R.sort((a,b)=>(b.n-b.d)-(a.n-a.d)).forEach((x,i)=>x.i=i+1);
  return R;
}

function vNajem(){
  if(!REAL)return `<div class="karta"><h2>Nájem a ceník</h2><p class="mala">Tabulku nájmu a výpočet ceníku vidí jen Tom a admin: klikněte nahoře na „Načíst data z dotazníku“ (s přihlášením).</p></div>`;
  setTimeout(njKresli,0);
  return `<div class="karta nj"><h2>Nájem a ceník <span class="mala">(jen Tom a admin · Reservanto ${esc(REAL.obdobi)})</span></h2>
  <div class="nj-sub"><button type="button" data-njsub="tab" class="${NJ.sub==='tab'?'on':''}"${njT('Co platí každý holič dnes, podle plného ceníku a v přechodu se stropem. Filtry, řazení a součty.')}>Tabulka nájmu</button>
  <button type="button" data-njsub="cenik" class="${NJ.sub==='cenik'?'on':''}"${njT(D.cena==='blok'?'Jak vznikla cena hodiny v bloku: postup, ceník, výhradní křesla, kontrola cíle a pravidla.':'Jak vznikly ceny hodin ve 4 pásmech: postup, mapa týdne, tabulka pásem, kontrola cíle a pravidla.')}>Jak vznikl ceník</button></div>
  <div id="njZkus"></div><div id="njObsah"></div></div><div id="njTip"></div><div id="njPop"></div>`;
}

function njZkus(){
  const o=NJ.over,v=k=>o[k]??D[k],zm=Object.keys(o).length,ST=starsi();
  return `<div class="nj-zkus"><b${njT('Dočasně změní výpočet jen tady, aby šlo vidět, co by se stalo. Nic se neukládá – trvale se ceník mění v Nastavení.')}>Zkusit jinak</b>
  ${ST?`<label${njT(cenaVarNazev(v('cena'))+': '+cenaVar(v('cena'))[4])}>ceník <select data-njo="cena">${CENA_VAR.map(x=>`<option value="${x[0]}"${v('cena')===x[0]?' selected':''} title="${esc(x[4])}">${esc(cenaVarNazev(x[0]))}</option>`).join('')}</select></label>`:''}
  <label${njT('O kolik víc má majitel vybrat proti dnešnímu nájmu (dotazník). Ceník se dopočítá tak, aby to vyšlo.')}>cíl +<input type="number" data-njo="prijem" value="${esc(v('prijem'))}" step="1" min="0" max="100"> %</label>
  ${ST?`<label${njT('Nejnižší cena hodiny křesla. Žádná hodina nebude levnější.')}>nejnižší <input type="number" data-njo="cMin" value="${esc(v('cMin'))}" step="5" min="0"> Kč/h</label>
  <label${njT('Nejvyšší cena hodiny křesla. Když na ni narazí 1. pásmo, ostatní pásma musí zdražit, aby se cíl vybral.')}>nejvyšší <input type="number" data-njo="cMax" value="${esc(v('cMax'))}" step="5" min="0"> Kč/h</label>`:''}
  <label${njT('Víkend (a u ceny bloku i okrajové časy 7–8 a 20–22): za cenu hodiny v bloku, za průměrnou sazbu všedních hodin (počítají se do cíle), nebo za nejnižší sazbu.')}>víkend <select data-njo="vikend"><option value="blok"${v('vikend')==='blok'?' selected':''}>cena hodiny v bloku</option><option value="prumer"${v('vikend')==='prumer'?' selected':''}>průměrná sazba</option><option value="min"${v('vikend')==='min'?' selected':''}>nejnižší sazba</option></select></label>
  ${ST?`<label${njT('Přechodné období: nájem se proti dnešku změní nejvýš o tolik procent. 0 = rovnou plný ceník.')}>strop přechodu ±<input type="range" data-njo="strop" min="0" max="100" step="5" value="${esc(v('strop'))}"> <b>${esc(v('strop'))} %</b></label>
  <label${njT('Zaškrtnuto: strop brzdí zdražení i zlevnění. Odškrtnuto: zlevnění platí hned celé, strop brzdí jen zdražení.')}><input type="checkbox" data-njdolu${NJ.dolu?' checked':''}> strop i na snížení</label>`:''}
  ${zm?`<button type="button" class="tl mal" data-njreset${njT('Vrátí hodnoty uložené v Nastavení.')}>vrátit uložené</button> <span class="nj-pozor">zkouška – neuloženo</span>`:''}
  <a class="mala" href="#majitel/nastaveni/atraktivita"${njT('Trvalé nastavení ceníku (uloží se pro všechny).')}>Nastavení ceníku →</a></div>`;
}

function njKresli(){
  const el=document.getElementById('njObsah');if(!el)return;
  NJ.X=njSpocti();NJ.R=njRadky(NJ.X);
  document.getElementById('njZkus').innerHTML=njZkus();
  if(NJ.sub==='cenik'){el.innerHTML=njCenik(NJ.X);return}
  el.innerHTML=`<div class="dlazdice" id="njDl"></div>
  <div class="nj-rf"><label${njT('Jen holiči, kterým plný ceník nájem zvýší, nebo jen ti, kterým ho sníží.')}>Plný ceník: <select data-njq="smer"><option value="">všichni</option><option value="up"${NJ.smer==='up'?' selected':''}>zdraží</option><option value="dn"${NJ.smer==='dn'?' selected':''}>zlevní</option></select></label>
  ${+(NJ.over.strop??D.strop)>0?`<label${njT('Jen holiči se žlutým polem – nájem by se změnil víc, než strop dovolí.')}><input type="checkbox" data-njq="jenSt"${NJ.jenSt?' checked':''}> jen holiči, kterým strop upraví nájem</label>`:''}
  <label${njT('Skryje holiče, kteří dnes nájem neplatí – nedá se u nich spočítat změna v % ani strop.')}><input type="checkbox" data-njq="bezNul"${NJ.bezNul?' checked':''}> skrýt holiče, kteří dnes neplatí</label>
  <label${njT('Skryje holiče pod 20 hodin měsíčně – jejich dnešní nájem s hodinami skoro nesouvisí.')}><input type="checkbox" data-njq="malo"${NJ.malo?' checked':''}> skrýt holiče pod 20 h měsíčně</label>
  <button type="button" class="tl mal" data-njzrus${njT('Vyprázdní filtry a vrátí původní pořadí. Panel Zkusit jinak nechá.')}>Zrušit filtry a řazení</button>
  <span${njT('Kolik holičů po filtrech zbývá. Řádek Celkem sčítá jen je.')}>Zobrazeno <b id="njPoc"></b></span></div>
  <div style="overflow-x:auto"><table class="nj-t"><thead id="njTh"></thead><tbody id="njTb"></tbody></table></div>
  <p class="mala">Klik na záhlaví řadí od největšího, další klik obráceně, třetí zruší řazení. Pole od–do: po kliknutí se ukážou tlačítka −/+, hodnotu lze i napsat; šipky ↑ ↓ a kolečko myši posunou o malý krok (se Shiftem o velký), Esc filtr zruší.
  Holiči, kteří v dotazníku neuvedli dnešní nájem, v tabulce nejsou. Výhradní křesla mají plný ceník = cena výhradního křesla.</p>`;
  njHlava();njTabulka();
}
// sloupec podílu pásem jen u ceníku v pásmech, sloupce se stropem jen když je strop zapnutý
function njSkryj(){const pp=(NJ.over.cena??D.cena)==='blok',st=!(+(NJ.over.strop??D.strop)>0);
  ['njTh','njTb'].forEach(id=>{const e=document.getElementById(id);if(e){e.classList.toggle('nj-bezpp',pp);e.classList.toggle('nj-bezst',st)}});
  if(!document.getElementById('njSkrCss')){const c=document.createElement('style');c.id='njSkrCss';c.textContent='.nj-bezpp tr>*:nth-child(5),.nj-bezst tr>*:nth-child(n+12){display:none}';document.head.appendChild(c)}}
function njHlava(){
  const F=NJ.F,S=NJ.SORT;njSkryj();
  document.getElementById('njTh').innerHTML=`<tr>${NJ_COL.map(x=>`<th class="${x.l?'l ':'r '}${x.s?'nj-sort':''}" data-njk="${x.k}"${njT(x.tip+(x.s?' Klik = řadit.':''))}><span class="nj-hn">${x.n}</span>${S.k===x.k?`<span class="nj-sm">${S.dir<0?'▼':'▲'}</span>`:''}</th>`).join('')}</tr>
  <tr class="nj-flt">${NJ_COL.map(x=>x.t==='od'?`<th>${['od','do'].map(m=>`<label class="nj-od"${njT(m==='od'?'Jen hodnoty od tohoto čísla výš. Klikněte do pole – ukážou se tlačítka −/+.':'Jen hodnoty do tohoto čísla. Klikněte do pole – ukážou se tlačítka −/+.')}>${m}<input class="nj-num${F[x.k]?.[m]?' akt':''}" data-f="${x.k}" data-m="${m}" placeholder="${m==='od'?'min':'max'}" inputmode="decimal" autocomplete="off" value="${esc(F[x.k]?.[m]??'')}"></label>`).join('')}</th>`
   :x.t==='txt'?`<th class="l"><input class="nj-txt" data-f="${x.k}" data-m="txt" placeholder="hledat" value="${esc(F[x.k]?.txt??'')}"></th>`
   :x.t==='sel'?`<th class="l"><select data-f="${x.k}" data-m="sel"><option value="">vše</option>${x.opt.map(o=>`<option${F[x.k]?.sel===o?' selected':''}>${o}</option>`).join('')}</select></th>`:'<th></th>').join('')}</tr>`;
}
const njNum=v=>{const x=parseFloat(String(v??'').replace(',','.').replace(/[\s ]/g,'').replace('−','-'));return isNaN(x)?null:x};
function njTabulka(){
  const R=NJ.R,X=NJ.X,s=+(NJ.over.strop??D.strop)||0;
  const T=f=>R.reduce((a,x)=>a+f(x),0),tD=T(x=>x.d),tN=T(x=>x.n),tS=T(x=>x.st),tU=R.filter(x=>x.u).length;
  const rzL=REAL.rozhL||[],rzS=rzL.reduce((a,r)=>a+(+r.castka_mesic||0),0),rzN=rzL.length,rzD=rzL.reduce((a,r)=>a+(+r.dnes_mesic||0),0),rzC=rzD*(1+(+(NJ.over.prijem??D.prijem)||0)/100);
  const dl=document.getElementById('njDl');
  if(dl)dl.innerHTML=`<div${njT('Součet dnešních nájmů holičů v tabulce (podle dotazníku).')}><b>${njC(tD)} Kč</b><span>majitel vybírá dnes</span></div>
   <div${njT(`Kolik majitel vybere, až všichni platí plný ceník. Cíl: dnešek + ${NJ.over.prijem??D.prijem} %; zaokrouhlením cen na 5 Kč může vyjít o kousek víc.`)}><b>${njC(tN)} Kč (${tN>=tD?'+':'−'}${Math.abs(njPr(tN,tD))} %)</b><span>po přechodu, plný ceník</span></div>
   <div${njT('Součet měsíčních plateb podle posledních rozhodnutí všech holičů (i těch, kteří v tabulce nejsou). V závorce rozdíl proti cíli: dnešek + cíl % z Nastavení.')}><b>${njC(rzS)} Kč${rzC?` (${rzS>=rzC?'+':'−'}${njC(Math.abs(rzS-rzC))})`:''}</b><span>podle rozhodnutí, ${rzN} holičů</span></div>
   ${s>0?`<div${njT('Kolik majitel vybere v přechodném období se zvoleným stropem.')}><b>${njC(tS)} Kč (${tS>=tD?'+':'−'}${Math.abs(njPr(tS,tD))} %)</b><span>v přechodu se stropem ±${s} %</span></div>
   <div${njT('U kolika holičů by se nájem změnil víc, než strop dovolí – v tabulce žlutě.')}><b>${tU}</b><span>holičů strop upraví</span></div>`:''}`;
  const F=NJ.F;
  let V=R.filter(x=>{
    if(NJ.smer==='up'&&!(x.n>x.d))return false;if(NJ.smer==='dn'&&!(x.n<x.d))return false;
    if(NJ.jenSt&&!x.u)return false;if(NJ.bezNul&&!(x.d>0))return false;if(NJ.malo&&x.h<20)return false;
    for(const [k,f] of Object.entries(F)){const v=x[k];
      if(f.txt&&!String(v).toLowerCase().includes(f.txt.toLowerCase()))return false;
      if(f.sel&&v!==f.sel)return false;
      if(NJ_KROKY[k]){const od=njNum(f.od),dd=njNum(f.do);if((od!=null||dd!=null)&&(v==null||(od!=null&&v<od)||(dd!=null&&v>dd)))return false}}
    return true});
  const S=NJ.SORT;
  if(S.k){const k=S.k;V.sort((a,b)=>{const x=a[k],y=b[k];if(x==null&&y==null)return 0;if(x==null)return 1;if(y==null)return -1;return (typeof x==='string'?x.localeCompare(y,'cs'):x-y)*S.dir})}
  const kh=(k,h)=>h>0?njC(k/h):'–';
  let o='';V.forEach(x=>{o+=`<tr><td class="mala">${x.i}</td><td class="l">${esc(x.j)}${x.v?` <span class="stitek pev">${esc(x.v)}</span>`:''}</td><td class="l">${x.p}</td><td class="r">${x.h}</td><td class="r">${x.pp==null?'–':x.pp+' %'}</td>
   <td class="r">${njC(x.d)}</td><td class="l mala"${njT(NJ_PUV[x.o])}>${x.o}</td><td class="r">${kh(x.d,x.hh)}</td><td class="r"><b>${x.dg==null?'–':njC(x.dg)}</b></td><td class="r">${njC(x.n)}</td><td class="r">${njZm(x.n,x.d)}</td>
   <td class="r${x.u?' nj-st':''}"><b>${njC(x.st)}</b></td><td class="r${x.u?' nj-st':''}">${kh(x.st,x.hh)}</td><td class="r">${njZm(x.st,x.d)}</td><td class="r">${x.u?`<span class="${x.ss>0?'nj-up':'nj-dn'}">${x.ss>0?'+':'−'}${njC(Math.abs(x.ss))}</span>`:''}</td></tr>`});
  const Su=f=>V.reduce((a,x)=>a+f(x),0),sD=Su(x=>x.d),sN=Su(x=>x.n),sS=Su(x=>x.st),sH=Su(x=>x.h),sHD=Su(x=>x.d>0?x.hh:0),sHH=Su(x=>x.hh),sPH=Su(x=>x.pp!=null?x.hh:0),sPP=sPH?Su(x=>x.pp!=null?x.pp*x.hh:0)/sPH:null;
  o+=`<tr class="soucet"><td></td><td class="l" style="white-space:nowrap"${njT('Součty a průměry jen za zobrazené holiče; Kč/h a podíl pásem vážené hodinami.')}><b>Celkem zobrazených</b></td><td></td><td class="r">${njC(sH)}</td><td class="r">${sPP==null?'–':Math.round(sPP)+' %'}</td><td class="r"><b>${njC(sD)}</b></td><td></td><td class="r">${kh(sD,sHD)}</td><td class="r"><b>${njC(Su(x=>x.dg||0))}</b></td>
   <td class="r"><b>${njC(sN)}</b></td><td class="r">${njZm(sN,sD)}</td><td class="r"><b>${njC(sS)}</b></td><td class="r">${kh(sS,sHH)}</td><td class="r">${njZm(sS,sD)}</td><td class="r">${njZm(sS,sN).replace(/ <span class="mala">.*?<\/span>/,'')}</td></tr>`;
  document.getElementById('njTb').innerHTML=(V.length?'':`<tr><td colspan="${NJ_COL.length}" class="l mala">Filtrům neodpovídá žádný holič.</td></tr>`)+o;
  njSkryj();document.getElementById('njPoc').textContent=V.length+' z '+R.length;
}

/* --- Jak vznikl ceník --- */
// varianta G – jednotná cena hodiny v bloku (Keksa 4. 12. 2026): místo pásem postup výpočtu ceny bloku, výhradní křesla a kontrola cíle
function njCenikG(X,v){
  const n10=x=>Math.ceil(Math.round(x*100)/1000)*10,c=X.cenaBloku,pr=+v('prijem')||0,podil=+v('blokPodil')>0?+v('blokPodil'):60;
  const vk=vyhrUseky(),vB=vyhrBez(),vH=vk.reduce((s,k)=>s+k.hod,0)+vB.reduce((s,r)=>s+(+r.hodin_tyden||0),0),dnesV=(X.cilB+X.pausal)/(1+pr/100);
  const kapT=D.kresla.length*60-vH,pv=X.pausal>0,pev=+v('blokPevna')>0;
  return `<div class="nj-cen">
  <h3>1. Postup krok za krokem</h3><ol class="nj-kroky">
  <li${njT('Součet dnešních nájmů všech holičů podle dotazníku (průměr uvedených měsíců), včetně holičů s výhradním křeslem.')}><b>Dnes holiči platí</b> dohromady <b>${njC(dnesV)} Kč</b> měsíčně. Cíl je o ${pr} % víc: <b>${njC(X.cilB+X.pausal)} Kč</b>.</li>
  <li${njT('Holič s výhradním křeslem platí pevnou částku za své hodiny bez ohledu na to, kolik jich odstříhá. Cena se počítá poměrně z ceny výhradního křesla v Nastavení.')}><b>Odečtou se paušály výhradních křesel</b>${pv?` (${new Set(vk.map(k=>k.holic)).size+vB.length} holičů, ${vH} h týdně): − ${njC(X.pausal)} Kč`:': žádné (výhradní cena je v Nastavení vypnutá)'}. Zbývá vybrat <b>${njC(X.cilB)} Kč</b> ze sdílených hodin.</li>
  <li${njT('Všední dny 8–20 = 12 h × 5 dní = 60 h týdně na křeslo. Výhradní hodiny se odečtou, měsíc = 4,33 týdne.')}><b>Sdílená kapacita</b>: ${D.kresla.length} křesel × 60 h − ${vH} výhradních h = ${njC(kapT)} h týdně × 4,33 = <b>${njC(X.kapS)} h měsíčně</b>.</li>
  <li${njT('Počítá se s tím, že si holiči zarezervují jen část sdílených hodin. Podíl se mění v Nastavení (Zarezervovaný podíl).')}><b>Zarezervuje se ${podil} %</b> sdílené kapacity = <b>${njC(X.blokH)} h měsíčně</b>.</li>
  <li${njT('Zaokrouhluje se nahoru na celé koruny, platby (směny, nájmy, paušály) nahoru na desetikoruny.')}>${pev?`Dopočtem na cíl by cena hodiny vyšla ${njC(X.cilB)} Kč ÷ ${njC(X.blokH)} h = ${njC(X.cenaBlokuVyp)} Kč, <b>cena je ale stanovená pevně: ${c} Kč</b> (Nastavení → Pevná cena hodiny v bloku).`:`<b>Cena hodiny v bloku</b> = ${njC(X.cilB)} Kč ÷ ${njC(X.blokH)} h = <b>${c} Kč</b> (nahoru na celé koruny).`} Stejná pro každou hodinu Po–Pá 8–20 v obou provozovnách.</li></ol>
  <h3>2. Ceník</h3>
  <table class="nj-pas"><tr><th class="l">Co</th><th class="r">Kč</th></tr>
  <tr><td class="l">Hodina ve směně, Po–Pá 8–20</td><td class="r"><b>${c}</b></td></tr>
  <tr><td class="l">3hodinová směna</td><td class="r">${njC(n10(3*c))}</td></tr>
  <tr><td class="l">4hodinová směna</td><td class="r">${njC(n10(4*c))}</td></tr>
  <tr><td class="l"${njT('Volba Víkend v Nastavení: cena hodiny v bloku, vlastní sazba, průměrná nebo nejnižší sazba.')}>Víkend${v('vikend')==='blok'?' a okrajové časy 7–8 a 20–22':''} za odstříhanou hodinu</td><td class="r">${njC(C_vik(X))}</td></tr></table>
  <h3>3. Výhradní křesla</h3>
  ${vk.length||vB.length?`<table class="nj-pas"><tr><th class="l">Křeslo</th><th class="l">Holič a časy</th><th class="r">h týdně</th><th class="r"${njT('Cena výhradního křesla × výhradní hodiny ÷ hodiny, za které cena platí (Nastavení), nahoru na desetikoruny.')}>Paušál Kč/měs.</th></tr>
   ${vk.map(k=>`<tr><td class="l"><b>${esc(k.kod)}</b> ${esc(k.nazev||'')}</td><td class="l">${esc(k.holic)}: ${esc(casText(k.cas))}</td><td class="r">${k.hod}</td><td class="r">${pv?njC(n10(k.najem)):'podle ceníku'}</td></tr>`).join('')}${vB.map(r=>`<tr><td class="l">neurčeno</td><td class="l">${esc(r.j)}: křeslo a časy zatím neurčené</td><td class="r">${njC(+r.hodin_tyden)}</td><td class="r">${njC(+r.pausal)}</td></tr>`).join('')}</table>`:'<p class="mala">Žádné výhradní křeslo.</p>'}
  <h3>4. Kontrola cíle</h3>
  <table class="nj-pas"><tr><td class="l">Cíl: dnes + ${pr} %</td><td class="r"><b>${njC(X.cilB+X.pausal)} Kč</b></td></tr>
  <tr><td class="l">Paušály výhradních křesel</td><td class="r">${njC(X.pausal)} Kč</td></tr>
  <tr><td class="l">${njC(X.blokH)} zarezervovaných h × ${c} Kč</td><td class="r">${njC(X.blokH*c)} Kč</td></tr>
  <tr class="soucet"><td class="l"${njT((pev?'Cena hodiny je stanovená pevně, proto se celkem liší od cíle.':'Rozdíl proti cíli vzniká zaokrouhlením ceny hodiny nahoru.'))}><b>Celkem při ${podil} % rezervací</b></td><td class="r"><b>${njC(X.pausal+X.blokH*c)} Kč</b></td></tr>
  <tr><td class="l"${njT('Kladné číslo = majitel vybere víc než cíl.')}>Rozdíl proti cíli</td><td class="r">${(X.pausal+X.blokH*c-X.cilB-X.pausal)>=0?'+':'−'}${njC(Math.abs(X.pausal+X.blokH*c-X.cilB-X.pausal))} Kč</td></tr></table>
  <p class="mala">Když si holiči zarezervují víc než ${podil} % sdílených hodin, majitel vybere víc, když méně, vybere méně. Kolik kdo zaplatí za přidělené směny, je v záložce <a href="#majitel/holici/vsichni">Holiči a křesla</a>; tabulka nájmu tady počítá se stejnými hodinami, jaké holiči odstříhali v Reservantu.</p>
  <h3>5. Pravidla</h3><ul class="nj-prav">
  <li><b>Zaokrouhlení</b>: cena hodiny nahoru na celé koruny, směny, nájmy a paušály nahoru na desetikoruny.</li>
  ${+v('strop')>0?`<li><b>Přechodný strop</b>: první ${esc(v('stropMes')??D.stropMes)} měsíce se nájem proti dnešku změní nejvýš o ±${esc(v('strop'))} % (výhradní křesla bez stropu).</li>`:''}
  <li><b>Zverimex po 20 h</b> zavřeno – večerní hodiny holičů Zverimexu se počítají v Old Place.</li>
  ${starsi()?`<li>Jiný způsob ceny (pásma, podíl z výdělku) lze vyzkoušet v panelu „Zkusit jinak“ nahoře, trvale v <a href="#majitel/nastaveni">Nastavení</a>.</li>`:''}</ul></div>`;
}
const C_vik=X=>X.C&&X.C.vikend!=null?X.C.vikend:X.sazbaVO;
function njCenik(X){
  const o=NJ.over,v=k=>o[k]??D[k],C=X.C,P=X.pasmo,NM=REAL.nM||3;
  if(v('cena')==='blok'&&X.cenaBloku)return njCenikG(X,v);
  const all=Object.keys(P).filter(k=>/^(OP|ZV)-\d-\d+$/.test(k)),hod=k=>+k.split('-')[2],okraj=k=>hod(k)<8||hod(k)>=20,vo=v('vikend')==='blok';
  const PT={1:'nejoblíbenější',2:'oblíbené',3:'méně oblíbené',4:'neoblíbené'};
  // odstříhané hodiny holičů v pásmech (bez výhradních křesel)
  const B={1:{h:0,k:0},2:{h:0,k:0},3:{h:0,k:0},4:{h:0,k:0},vikend:{h:0,k:0}};
  X.radky.filter(x=>!x.v&&x.h.dnesDot!=null).forEach(x=>(x.pol||[]).forEach(q=>{const k=njKlic(x.h.prov,q),b=k==='vikend'||(vo&&okraj(k))?'vikend':P[k];if(!B[b])return;B[b].h+=q.h;B[b].k+=q.h*q.cena}));
  const cena=b=>{if(C.ceny&&C.ceny[b]!=null)return C.ceny[b];const ks=all.filter(k=>P[k]===b&&!okraj(k)).map(C.fn);return ks.length?ks.reduce((a,c)=>a+c,0)/ks.length:null};
  const rozp=b=>{const ks=all.filter(k=>P[k]===b&&!(vo&&okraj(k))).map(C.fn),mn=Math.min(...ks),mx=Math.max(...ks);return Math.round(mn)===Math.round(mx)?'':` <span class="mala">(${njC(mn)}–${njC(mx)})</span>`};
  const slotu=b=>all.filter(k=>P[k]===b&&!okraj(k)).length,okr=b=>all.filter(k=>P[k]===b&&okraj(k)).length;
  const vyb=[1,2,3,4].reduce((a,b)=>a+B[b].k,0),vik=B.vikend.k,cil=X.cil,dnes=X.dnesDot;
  const rezim=v('cena')==='trzba',pasmaR=v('cena')==='pasma';
  const p=C.param,Zn=zakPlneni()?'plnění (jaký podíl hodin, kdy byl holič v práci, se obsadil zákazníkem)':'obsazenost křesel zákazníky';
  const na90=[1,2,3,4].filter(b=>Math.round(cena(b))>=+v('cMax'));
  let h=`<div class="nj-cen">
  <h3>1. Postup krok za krokem</h3><ol class="nj-kroky">
  <li${njT('Data: rezervace z Reservanta za období dotazníku, obě provozovny, Po–Pá po hodinách.')}><b>Zájem zákazníků o každou hodinu</b> týdne v obou provozovnách: ${Zn}${+D.zakSpol?', pro každou hodinu z Old Place i Zverimexu dohromady':''}${+D.zakHlad?', vyhlazeno se sousedními hodinami (25 / 50 / 25 %)':''}.</li>
  ${rezim?`<li${njT('Převis = kolik holičů o hodinu stojí (přání z dotazníku) na jedno sdílené křeslo. β určuje, jak moc převis cenu zvedá.')}><b>Hodnota hodiny</b> = zájem zákazníků × převis holičů<sup>β</sup> (β = ${esc(D.beta)}). Hodina, o kterou stojí zákazníci i holiči, má nejvyšší hodnotu.</li>`:''}
  <li${njT('Všední hodiny 8–20 obou provozoven (120 hodin týdně) seřazené podle hodnoty a rozdělené na čtvrtiny. Okrajové časy 7–8 a 20–22 jsou vždy ve 4. pásmu.')}><b>Pořadí a 4 pásma</b>: hodiny 8–20 se seřadí podle hodnoty a rozdělí na čtvrtiny – 1. pásmo nejoblíbenější čtvrtina, 4. pásmo nejméně oblíbená. Ráno 7–8 a večer 20–22 jsou vždy ve 4. pásmu.</li>
  <li${njT('Cena hodiny = stejné procento z toho, co si v ní holič průměrně vydělá. Cena pásma je vážený průměr cen jeho hodin podle odstříhaných hodin.')}><b>Cena pásma</b>${pasmaR&&p!=null?` = základní sazba ${njC(p)} Kč × poměr pásma (${[1,2,3,4].map(b=>String(+D['r'+b]).replace('.',',')).join(' / ')})`:''}${rezim&&p!=null?` = ${(100*p).toLocaleString('cs-CZ',{maximumFractionDigits:1})} % z očekávané tržby ${njC(D.trzbaH)} Kč za hodinu se zákazníkem × hodnota hodiny`:''}, průměr za pásmo, zaokrouhleno na 5 Kč, vždy mezi <b>${njC(v('cMin'))}</b> a <b>${njC(v('cMax'))} Kč/h</b>.</li>
  <li${njT('Procento se hledá postupným půlením, dokud výnos ze stejných hodin jako dosud nedá cíl.')}><b>Dopočet na cíl</b>: ${pasmaR?'základní sazba':'procento'} se nastaví tak, aby holiči za <b>stejné hodiny jako dosud</b> zaplatili dnešních ${njC(dnes)} Kč + ${esc(v('prijem'))} % = <b>${njC(cil)} Kč</b> měsíčně. Víkend ${v('vikend')==='blok'?'a okrajové časy 7–8 a 20–22 za cenu hodiny v bloku (sazba z Nastavení)':v('vikend')==='min'?'za nejnižší sazbu':'za průměrnou sazbu všedních hodin a počítá se do cíle'}.</li></ol>
  ${C.pozn?`<p class="warn">${esc(C.pozn)}</p>`:''}
  <h3>2. Tabulka pásem</h3>
  <table class="nj-pas"><tr><th class="l">Pásmo</th><th class="r"${njT('Kolik hodin týdně (obě provozovny dohromady, Po–Pá 8–20) do pásma patří; v závorce okrajové časy 7–8 a 20–22.')}>Hodin týdně</th><th class="r"${njT('Cena za hodinu křesla. V závorce rozpětí, pokud se ceny hodin v pásmu liší.')}>Kč / hodina</th>
   <th class="r"${njT('Kolik hodin měsíčně v pásmu holiči dosud odstříhali (Reservanto).')}>Odstříháno h/měs.</th><th class="r"${njT('Odstříhané hodiny × cena = kolik pásmo majiteli vynese měsíčně.')}>Vynese Kč/měs.</th><th class="r">Podíl</th></tr>
  ${[1,2,3,4].map(b=>`<tr><td class="l"><span class="stitek st${4-b}">${b}</span> ${PT[b]}</td><td class="r">${slotu(b)}${okr(b)?` <span class="mala">(+${okr(b)})</span>`:''}</td><td class="r"><b>${njC(cena(b))}</b>${rozp(b)}${na90.includes(b)?` <span class="warn" ${njT('Cena narazila na nejvyšší sazbu – při vyšším stropu by toto pásmo zdražilo a ostatní zlevnila.')}>strop</span>`:''}</td><td class="r">${njC(B[b].h)}</td><td class="r">${njC(B[b].k)}</td><td class="r">${njC(100*B[b].k/(vyb+vik||1))} %</td></tr>`).join('')}
  <tr><td class="l">Víkend${v('vikend')==='blok'?' + okrajové časy':''}</td><td class="r">So–Ne${v('vikend')==='blok'?', 7–8, 20–22':''}</td><td class="r"><b>${njC(C.vikend)}</b></td><td class="r">${njC(B.vikend.h)}</td><td class="r">${njC(vik)}</td><td class="r">${njC(100*vik/(vyb+vik||1))} %</td></tr>
  <tr class="soucet"><td class="l"><b>Celkem</b></td><td></td><td class="r">${njC((vyb+vik)/((B[1].h+B[2].h+B[3].h+B[4].h+B.vikend.h)||1))} <span class="mala">průměr</span></td><td class="r"><b>${njC(B[1].h+B[2].h+B[3].h+B[4].h+B.vikend.h)}</b></td><td class="r"><b>${njC(vyb+vik)}</b></td><td class="r">100 %</td></tr></table>
  <h3>3. Kontrola cíle</h3>
  <table class="nj-pas"><tr><td class="l"${njT('Součet dnešních nájmů holičů ve sdílených křeslech podle dotazníku.')}>Majitel vybírá dnes</td><td class="r">${njC(dnes)} Kč</td></tr>
  <tr><td class="l">Cíl: dnes + ${esc(v('prijem'))} %</td><td class="r"><b>${njC(cil)} Kč</b></td></tr>
  <tr><td class="l">Vynesou všední hodiny (pásma 1–4)</td><td class="r">${njC(vyb)} Kč</td></tr>
  <tr><td class="l">Vynese víkend</td><td class="r">${njC(vik)} Kč</td></tr>
  <tr class="soucet"><td class="l"${njT('Rozdíl proti cíli vzniká zaokrouhlením cen pásem na 5 Kč.')}><b>Celkem podle ceníku</b></td><td class="r"><b>${njC(vyb+vik)} Kč</b> <span class="mala">(${vyb+vik>=cil?'+':'−'}${Math.abs(Math.round(1000*((vyb+vik)/(cil||1)-1))/10).toLocaleString('cs-CZ')} % proti cíli)</span></td></tr></table>
  <p class="mala">Výhradní křesla se počítají zvlášť (cena výhradního křesla) a v kontrole cíle nejsou.</p>
  <h3>4. Pravidla, která ceník upravila</h3><ul class="nj-prav">
  <li${njT('Nižší plnění v poledne může být oběd holičů, ne menší zájem zákazníků.')}><b>Poledne 12–14 nejníž ve 3. pásmu</b>: ${+D.poledne?'zapnuto':'vypnuto'}.</li>
  <li${njT('Aby se ceník neměnil skokem, hodina se při čtvrtletním přepočtu posune nejvýš o jedno pásmo proti zafixovanému ceníku.')}><b>Posun nejvýš o 1 pásmo</b> proti zafixovanému ceníku: ${+D.pasmaPosun&&D.pasmaPred?`zapnuto, zafixováno ${esc(D.pasmaPredKdy||'')}; přidrženo ${X.drzeno} hodin`:+D.pasmaPosun?'zapnuto, ale ceník zatím není zafixovaný (Nastavení → Zafixovat ceník)':'vypnuto'}.</li>
  <li${njT('Nejvyšší sazba z Nastavení. Když na ni 1. pásmo narazí, zbytek cíle musí vybrat ostatní pásma.')}><b>Strop ${njC(v('cMax'))} Kč/h</b>: ${na90.length?`narazilo na něj ${na90.map(b=>b+'. pásmo').join(', ')}`:'žádné pásmo na něj nenarazilo'}.</li>
  <li><b>Zverimex po 20 h</b> zavřeno – večerní hodiny holičů Zverimexu se počítají za ceny Old Place.</li></ul>
  <h3>5. Mapa týdne</h3>
  <p class="mala">Barva = pásmo. Po najetí myší na hodinu: zájem zákazníků (vytíženost / plnění), přání holičů a pásmo. Vpravo cena hodiny.</p>
  ${mapyCen(X)}</div>`;
  return h;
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
    if(t.closest('[data-njzrus]')){NJ.F={};NJ.SORT={k:null,dir:-1};NJ.smer='';NJ.jenSt=NJ.bezNul=NJ.malo=false;skryjPop();njKresli();return}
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
    if(t.dataset?.njdolu!=null){NJ.dolu=t.checked;njKresli();return}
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

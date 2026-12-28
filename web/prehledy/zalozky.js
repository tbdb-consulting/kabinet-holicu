// Společná lišta záložek Přehledů (krok 4 sjednocení, Keksa 1. 12. 2026). Vloží se do záhlaví každé stránky Přehledů.
(function(){
  const Z=[['','Přehledy'],['rozvrh/','Rozvrh křesel'],['dotaznik/','Výsledky dotazníku'],['dotaznik-hodiny/','Dotazník po hodinách'],['dotaznik-fransiz/','Dotazník franšíz'],['kontrola-fixu/','Kontrola fixu'],['eet/','EET 2.0'],['import/','Import z Reservanta'],['podklady/','Podklady'],['../#majitel/nastaveni','Aplikace – Nastavení a Dopad →'],['../#majitel/najem','Nájem a ceník →'],['../#majitel/simulace','Simulace směn →']];
  const tady=location.pathname.replace(/\/index\.html$/,'/'),koren=tady.replace(/\/prehledy\/.*$/,'/prehledy/');
  const st=document.createElement('style');
  st.textContent='.zal{display:flex;flex-wrap:wrap;gap:2px 14px;margin:6px 0 0;font-size:12.5px}.zal a{color:#fff;opacity:.8;text-decoration:none;border-bottom:2px solid transparent;padding-bottom:2px}.zal a.on{opacity:1;font-weight:bold;border-bottom-color:#fff}.zal a:hover{opacity:1}';
  document.head.appendChild(st);
  const n=document.createElement('nav');n.className='zal';
  n.innerHTML=Z.map(([h,t])=>{const url=koren+h,on=h.startsWith('..')?false:h?tady===koren+h:tady===koren;return '<a href="'+url+'"'+(on?' class="on"':'')+'>'+t+'</a>'}).join('');
  const hdr=document.querySelector('header');if(hdr)hdr.appendChild(n);
})();

// Oznámení do telefonu (Web Push) – Kabinet holičů, Keksa 14. 12. 2026.
// Volá ji databáze (aplikace.oznameni_odesli přes pg_net) s tajným heslem v hlavičce x-kabinet; heslo ověřuje databáze.
// Klíče VAPID si při prvním běhu vytvoří sama a uloží do databáze (aplikace.oznameni_nastaveni); v kódu žádný klíč není.
// Text oznámení skládá databáze (public.oznameni_davka) – bez jména zákazníka a bez obsahu zprávy.
// Nasazeno bez ověření JWT (verify_jwt = false), protože ji nevolá přihlášený uživatel.
import webpush from "npm:web-push@3.6.7";
import { createClient } from "npm:@supabase/supabase-js@2";

const odpoved = (o: unknown, s = 200) => new Response(JSON.stringify(o), { status: s, headers: { "Content-Type": "application/json" } });

Deno.serve(async (req: Request) => {
  const tajne = req.headers.get("x-kabinet") ?? "";
  if (req.method !== "POST" || !tajne) return odpoved({ chyba: "pristup" }, 401);
  const sb = createClient(Deno.env.get("SUPABASE_URL")!, Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!);
  let { data, error } = await sb.rpc("oznameni_davka", { p_tajne: tajne });
  if (error) return odpoved({ chyba: "pristup" }, 403);
  if (!data.klice) {
    const k = webpush.generateVAPIDKeys();
    ({ data, error } = await sb.rpc("oznameni_davka", { p_tajne: tajne, p_verejny: k.publicKey, p_soukromy: k.privateKey }));
    if (error || !data.klice) return odpoved({ chyba: "klice" }, 500);
  }
  webpush.setVapidDetails("https://tbdb-consulting.github.io/kabinet-holicu/", data.verejny, data.soukromy);
  const vysledky: unknown[] = [];
  let poslano = 0, chyb = 0;
  for (const p of data.polozky ?? []) {
    const dobre: number[] = [], mrtve: number[] = [];
    let posledni = "";
    const telo = JSON.stringify({ title: "Kabinet holičů", body: p.text, tab: p.tab, pocet: p.pocet });
    for (const o of p.odbery ?? []) {
      try {
        await webpush.sendNotification({ endpoint: o.endpoint, keys: { p256dh: o.p256dh, auth: o.auth } }, telo, { TTL: 43200, urgency: "high" });
        dobre.push(o.id);
      } catch (e) {
        const s = (e as { statusCode?: number }).statusCode;
        if (s === 404 || s === 410) mrtve.push(o.id);
        posledni = s ? "stav " + s : String((e as Error).message ?? e).slice(0, 120);
      }
    }
    const ok = dobre.length > 0;
    ok ? poslano++ : chyb++;
    vysledky.push({ ids: p.ids, ok, dobre, mrtve, chyba: ok ? null : (p.odbery ?? []).length ? posledni : "bez zařízení" });
  }
  if (vysledky.length) await sb.rpc("oznameni_vysledek", { p_tajne: tajne, p_vysledky: vysledky });
  return odpoved({ poslano, chyb });
});

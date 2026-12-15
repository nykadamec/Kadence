# Plán: vylepšení jádra chiaki-ng v Robz Play

> Rozsah: `lib/` — centrální knihovna, která zajišťuje PS5 Remote Play stream
> (Takion transport, UDP příjem, FEC, video/audio příjem, feedback, congestion).
> GUI (`gui/src`) ani shader/frame-gen se v tomto plánu nemění.

Stav: **návrh, čeká na schválení.** Nic zatím není přejmenováno ani commitnuto.

---

## 1. Proč to vaše aplikace reálně bolí (a co to znamená na obrazovce)

| Problém v jádru | Co uživatel vidí |
|---|---|
| P*P-frame zahozený, čekáme na IDR; po 8 pokusech žádný další pokus | **Obraz zamrzne navěky** až do odpojení, hlavně na Wi‑Fi. |
| Congestion control posílá PS5 „vymyšlenou“ ztrátu (smíchaná EMA) | PS5 sama sebe nastaví na příliš vysoký bitrate, hned zase spadne → **cukání kvality**. |
| Windows: decode & síťová vlákna bez priority, 15,6 ms timer | **Mikro‑stuttery** při 60 FPS, výpadky zvuku na slabších PC. |
| Každý UDP paket `malloc`+`realloc`, každý frame `memset` 2–4 MB | Scheduler jitter, přerušované av/zvuky při 100 Mbps. |
| `have_ref_frame` hlásí „ok“, i když referenční frame zahořela ve video okně | **Zelené/rozmazané prudké změny scény** (požadovalo by se IDR, ale my ho nechceme). |

Všechny zásahy jsou v `lib/`, takže **nezmění API frontendů** (`session.h`, `ECHO`, Android, Switch), pokud nebude výslovně dohodnuto jinak.

---

## 2. Balíky zásahů (A–F)

| Balík | Co dělá | Soubory | Riziko | Efekt |
|---|---|---|---|---|
| **A** Stabilita | IDR watchdog (nekončí po 8 pokusech; přepne na 1 s cyklus; volá corrupt-frame, aby se recykly dekodéru vyčistily), fix „packet loss“ výpočtu v congestion controlu | `lib/src/videoreceiver.c`, `lib/src/congestioncontrol.c` | Nízké | Zafixuje zamrznutí obrazu |
| **B** Windows latence | Prioritizace síťových/decode vláken (`SetThreadPriority`), `timeBeginPeriod(1)` pro session | `lib/src/thread.c`, `lib/src/session.c` | Nízké | Menší stutter na Windows |
| **C** Alokace | pool 1500‑B bufferů pro Takion recv místo `malloc` na paket; odstranit zero‑init celého framebufferu (init jen nedoručených unit) | `lib/src/takion.c`, `lib/src/frameprocessor.c` | Střední | Menší jitter, méně mallocu |
| **D** Reference frame | Rozlišit „obsah byl dekódován“ od „byl jen přijat“; jinak IDR | `lib/src/videoreceiver.c` | Střední | Čistější obraz při prudkých přechodech |
| **E** Zpětná vazba | ztrátová logika posílá skutečnou ztrátu (ne `total * EMA`); EMA jen jako zpoždění pro spike filtr | `lib/src/congestioncontrol.c` | Střední | Stabilnější bitrate |
| **F** Observabilita | `CHIAKI_LOGI` se kratšími rozsahy: 1× za sekundu agregace (lze zapnout verbose), metrika „frames lost / s“ ve stávajícím `frames_lost_total` | `lib/src/videoreceiver.c`, `lib/src/frameprocessor.c`, `gui` jen čtení existující metriky | Nízké | Debug bez zpomalení loggováním |

**Doporučené pořadí:** A → B → C → E → D → F.
A a B bez API změn, jsou nejrychlejší a okamžitě měřitelné.

---

## 3. Konkrétní zásahy

### A. IDR watchdog — `videoreceiver.c`
- Odstranit `idr_retry_count < 8` mez; po 4 rychlých pokusech přejít na 1 s periodu **navěky**.
- Při každém delším čekání (> 500 ms) poslat `stream_connection_send_corrupt_frame(...)`, aby dekodér zahozené P‑framy zrušil a šel na čistý IDR.
- Event `CHIAKI_EVENT_VIDEO_FEC_FAILURE` vyslat jen **jednou** na začátek čekání (dnes se posílá pokaždé).
- Test: simulace zahození 3 P‑framů, očekávaný IDR v < 300 ms.

### B. Windows priority a timer
- `thread.c`: pod `_WIN32` volit `SetThreadPriority` lokálně per‑typ (video recv, feedback, decode) s `THREAD_PRIORITY_TIME_CRITICAL`.
- `session.c`: `timeBeginPeriod(1);` při startu session, `timeEndPeriod(1)` při konci.
- Test: Windows build, měření p99 intervalu mezi FEC okny.

### C. Alokace
- `takion.c:1207`: 8 slotů × 1500 B ring, jen fallback na `malloc`, pokud obsazeno.
- `frameprocessor.c:145`: `memset` jen pro sloty, které nebyly přijaty (`!unit->data_size`), O(n) na unitách ne na mega.
- Test: MUnit test, kontroluje, že po 1000 framech je počet `malloc` z `takion_loop` nula.

### D. Reference frames
- `have_ref_frame` kontroluje jen „slot byl nastaven“, ne „obsah byl dekódován“. Rozšířit o `frame_decoded` bitset 16 bitů vedle `reference_frames`.
- Test: scénář, kde jedna reference padla ve FEC a kontrola vyhodí `succ = false` a IDR.

### E. Congestion control
- EMA jen pro detekci spike (aby spiknutí nevyvolalo skok bitrate), ale **raw ztráta** jde do packetu.
- Odstranit rekonstrukci `received = total - reported_lost`; poslat reálné `received / lost`.

### F. Observabilita
- Frame processor: agregovat statistiky „missing units / FEC ok“ za 1 s a vypsat `LOGI` jednou, ne při každém paketu.
- Nezavádět nové GUI, jen čte `frames_lost_total` (už existující).

---

## 4. Co **neděláme** v tomto plánu
- Nepřepisujeme GUI, shadery, telemetrii, frame‑gen.
- Nezasahujeme do `ncnn` podmodulu.
- Neměníme `session.h` veřejné API ani `ChiakiVideoSampleCallback` (změny D a C jsou interní).
- Necommitneme nic do `main` bez tvého potvrzení.

---

## 5. Validace (návrh; potvrď prosím)
1. `cmake --build build-macos` musí projít.
2. `ctest --test-dir build-macos` — Chiaki unit testy.
3. Nové testy:
   - IDR watchdog (simulace ztrát P‑framů, ověření requestu a corrupted‑frame eventu).
   - Congestion control: raw loss vs EMA.
   - FEC: test, že `frames_lost` odpovídá reálným unitům.
4. Ruční PS5 test (tvůj, pokud chceš): Wi‑Fi stream, 10 minut hry, sledovat logy a počet zamrznutí.

---

## 6. Otevřené otázky
1. Potvrď pořadí **A → B → C → E → D → F**, nebo ho uprav.
2. Mají být změny v jednom branchi s jedním PR, nebo jeden balík = jeden commit / jeden PR?
3. Chceš, abych do v1 přidal i C (alloc pool), nebo pomalejší začneme A+B a zbytek až po prvním měření?
4. Souhlasíš s tónem „nic necommitovat, jen připravit patch + testy“?

# Robz Play na macOS: z čeho vybírat

Zjednodušený seznam toho, co mají SmoovPlay a Veyra-NRVideo a co by se mohlo hodit nám. Platí jen pro macOS. Položky určené jen pro Windows jsou vynechané.

- Zpracováno 6. 12. 2026. Zdroje jsou v oddíle 7.
- Čísla obou projektů jsou jejich vlastní měření. Na PS5 ani na monitoru jsem nic neměřil.
- Náročnost je hrubý odhad: **S** hodiny až den, **M** dva až pět dní, **L** týden a víc.
- Na výběr stačí napsat čísla, například „A1, E1, B1".

## 1. Přehled

### Plynulost

| ID | Co | Co ti to přinese | Náročnost |
|---|---|---|---|
| A1 | Vyhlazení propadů pod 30 fps | GTA VI na běžném PS5 občas spadne pod 30 fps. Dnes obraz na 50 až 67 ms ztuhne a pak skočí. Po úpravě se místo toho krátce zpomalí. Během propadu přibude 17 až 50 ms latence. | M |
| A2 | Vyrovnání her mezi 40 a 60 fps | Hry s volným počtem snímků se přestanou střídat krok krátký a dlouhý. | M |
| A3 | Hra s 60 fps na monitoru 120 Hz | Ve stylu „120 FPS" by to mělo už fungovat: jeden vygenerovaný snímek mezi dvěma skutečnými. Jde jen o ověření a popis v aplikaci. | S |
| A7 | Ruční volba „hra běží na 30 fps" | Záchrana pro chvíli, kdy automatická detekce tmavou scénu špatně přečte a pohyb je nepravidelný. | S |
| A6 | Lepší rozpoznání střihů | Méně rozmazaných snímků při střihu a méně zbytečného vypnutí generování při rychlém otočení kamery. | S až M |
| A5 | Tlumení blikání vygenerovaných snímků | Vegetace a jemné vzory přestanou při pohybu blikat. | L |

### Zvuk a latence

| ID | Co | Co ti to přinese | Náročnost |
|---|---|---|---|
| B1 | Zvuk v rytmu s obrazem a bez praskání | Zvuk se přizpůsobí skutečnému zpoždění obrazu. Dnes mají zvuk a obraz zpoždění každé své vlastní. Při krátkém zaseknutí obrazu navíc zvuk nepraská. | S, odolnost proti praskání M |
| B2 | Měření latence v aplikaci | Aplikace sama změří a ukáže, kolik latence přidává Remote Play a kolik generování snímků. | M |

### Kvalita obrazu

| ID | Co | Co ti to přinese | Náročnost |
|---|---|---|---|
| C1 | Lepší zvýšení rozlišení | Ostřejší obraz na větším monitoru. Dnešní model je určený pro anime; vyzkoušet model pro reálné záběry. | S na vyzkoušení, M na zařazení |
| C3 | HDR převáděné do SDR | Hry v HDR nebudou na běžném monitoru vybledlé. HDR spolu s generováním snímků je u nás neozkoušené. | M |
| C2 | Upozornění na nízký skutečný bitrate | Aplikace řekne, když konzole posílá mnohem méně, než je nastaveno, například 8 místo 100 Mbps. | S |

### Stabilita streamu

| ID | Co | Co ti to přinese | Náročnost |
|---|---|---|---|
| D1 | Automatické obnovení streamu | Když stream spadne uprostřed hry, aplikace se sama znovu připojí a napíše, na co čeká. Dnes zobrazí chybu a vrátí se na domovskou obrazovku. | M |
| D3 | Filtr zákmitů spouště L2 a R2 | Spoušť na PS5 nezůstane zamáčknutá, když zakmitá a padne síťový paket. | S |

### Měření a nastavení

| ID | Co | Co ti to přinese | Náročnost |
|---|---|---|---|
| E1 | 1% low na obrazovce | Uvidíš cukání, které průměrné FPS skryje. | S |
| E3 | Zpráva o streamu na konci hraní | Souhrn toho, kolik snímků přišlo pozdě, jaký byl bitrate a kde obraz cukal. | S |
| E4 | Automatické nastavení při prvním startu | Aplikace změří kartu a navrhne nastavení. Máme to v plánu v README. | M |
| E2 | Diagnostický záznam hraní | Jeden soubor k odeslání, ze kterého je vidět příčina problémů. | M |
| E5 | Testovací režim na hře s 60 fps | Zkontroluje, jak dobře generování funguje a zda stíhá, i bez hry, která běží na 30 fps. | M |

### Jen pro Mac

| ID | Co | Co ti to přinese | Náročnost |
|---|---|---|---|
| M1 | Snímky zůstanou celou dobu na GPU | Dnes se při zapnutém generování každý snímek vrátí z GPU do paměti procesoru a zase zpět. SmoovPlay srovnává svou nativní verzi pro macOS s verzí v Pythonu: všechny přidané snímky včas (100 % místo 67 %) a medián zpoždění 29,8 ms místo 42,5 ms. | L |
| M2 | Rychlejší generování pro slabší Apple čipy | Odlehčený model nebo Core ML. SmoovPlay naměřil na M5 Pro, že Core ML na GPU je rychlejší než PyTorch MPS (22,7 proti 24,7 ms na snímek). Naši vlastní implementaci ve Metalu to samo o sobě nezlepší. | M až L |

### Nejdřív zjistit, jestli to potřebujeme

| ID | Co | Co je známo | Náročnost |
|---|---|---|---|
| A4 | Napojení časování na obnovovací frekvenci monitoru | Veyra tím odstranila střídání opakovaného a chybějícího snímku. U nás nemáme naměřeno, jestli k tomu dochází. | M až L, až po E1 |
| D2 | Konzole odmítne připojení | U Veyry jde o častý problém. Nevíme, jestli se děje i u nás. | S po reprodukci |
| D4 | Patche pro připojení přes PSN mimo domov | Veyra jich má sedm. Nezjištěno, jestli se nás týkají. | S na prozkoumání |

### Navíc, stream nezlepšuje

| ID | Co | Co ti to přinese | Náročnost |
|---|---|---|---|
| C4 | Instant replay a video „před a po" | Posledních 30 s až 5 minut se uloží jedním tlačítkem, s vygenerovanými snímky a zvukem hry. | L |
| C5 | Barevné filtry a LUT | Úprava barev obrazu podle předlohy. | M |

## 2. Co už na Macu máme

Tyto věci oba projekty také řeší, takže je není potřeba plánovat.

- Přijímací UDP buffer 4 MiB a spolehlivé posílání tlačítek (Veyra na to má vlastní patche).
- Značení síťového provozu jako video v reálném čase a vyšší priorita vláken na macOS. Oba projekty popsané nemají.
- Rychlejší obnova po ztrátě klíčového snímku a vyhlazení hlášené ztráty paketů. Také jen my.
- Dekódování VideoToolboxem bez kopírování, pokud je v nastavení zapnuté a generování snímků je vypnuté.
- Pauza rozhraní AWDL během streamu. Aktivní AWDL (AirDrop a Handoff) umí na Wi-Fi způsobit cukání. Ani jeden z projektů to popsané nemá.
- Generování RIFE nativně ve Metalu a MPSGraph. SmoovPlay oficiálně podporuje jen Windows.
- Přehled se skutečným bitrate, ztrátou paketů a ztracenými snímky.

## 3. Poznámky k výběru

- **A1 je nejčastější stížnost uživatelů obou projektů u GTA VI.** SmoovPlay na simulovaných propadech naměřil výrazně pravidelnější pohyb. Jeden uživatel s GTA VI ale uvádí, že čísla 1% low se po zapnutí téměř nezměnila, i když mu propad méně vadil.
- **B1** u SmoovPlay funguje tak, že se měří zpoždění obrazu a zvuk se drží o stejnou dobu. U nás je potřeba nejdřív změřit skutečný posun mezi zvukem a obrazem. Podle kódu výchozí nastavení samo o sobě drží zvuk ve frontě zhruba 100 ms.
- **C3:** HDR výstup na HDR monitor jsme na Macu neověřili. Nejjednodušší cesta je HDR převést do SDR, což umí SmoovPlay.
- **C1:** zvýšení rozlišení běží na Macu přes ncnn a Vulkan, zatímco generování snímků máme ve Metalu. Výkon zvýšení rozlišení na Macu jsem neměřil.
- **M1** je největší rezerva, kterou na Macu vidím. Znamená ale přepsat cestu snímku od dekodéru až na obrazovku.
- **E4:** SmoovPlay nabízí návrh s tlačítkem „Použít". Veyra nastavení mění sama a část uživatelů si na to stěžuje.

## 4. Co si radši nebrát

- NVIDIA VFG jako model. Veyra #145 uvádí pády na kartách RTX 40. Licence navíc zakazuje zveřejnit měření.
- Python jako běhové prostředí. Instalace SmoovPlay trvá 10 až 20 minut.
- Vyšší latence výměnou za méně ztracených snímků. Veyra to zavedla a po připomínkách uživatelů zase stáhla.
- Tiché změny nastavení aplikací.

## 5. Navrhované pořadí na Macu

1. **Měření (S):** E1, E3, C2. Bez čísel nevíme, které úpravy plynulosti něco znamenají.
2. **Rychlá zlepšení (S):** B1, D3, A3.
3. **Největší posun pro GTA VI (M):** A1, D1, E4.
4. **Kvalita obrazu:** C1, potom C3.
5. **Větší úkoly:** M1, B2, E2, M2.
6. **Zjistit, jestli jsou potřeba:** A4, D2, D4.

## 6. Co bylo vynecháno oproti plnému srovnání

- Režim zobrazení s nízkou latencí přes VRR a trhání obrazu. Na Windows tím SmoovPlay šetří asi 12 ms v okně, na macOS nemá obdobu.
- Vyšší priorita grafické karty ve Windows. Na macOS už ji máme.

## 7. Zdroje

### SmoovPlay

- [README](https://github.com/smoovplay/smoovplay), [docs/DEVELOPING.md](https://github.com/smoovplay/smoovplay/blob/main/docs/DEVELOPING.md) a [CHANGELOG](https://github.com/smoovplay/smoovplay/blob/main/CHANGELOG.md).
- [docs/macos.md](https://github.com/smoovplay/smoovplay/blob/main/docs/macos.md): měření RIFE na Apple Silicon.
- Issue: [#84](https://github.com/smoovplay/smoovplay/issues/84), [#80](https://github.com/smoovplay/smoovplay/issues/80), [#67](https://github.com/smoovplay/smoovplay/issues/67), [#58](https://github.com/smoovplay/smoovplay/issues/58), [#46](https://github.com/smoovplay/smoovplay/issues/46), [#44](https://github.com/smoovplay/smoovplay/issues/44).

### Veyra-NRVideo

- [README](https://github.com/Likely7/Veyra-NRVideo) a poznámky k vydáním 2.1.1 až 2.2.4.
- Dokumenty ve složce `docs/`: `FG_60HZ_PACING`, `LIVE_LATENCY_REVIEW`, `DEDUP_STUTTER_REPAIR`, `PS5_SDR_CODE_VALUES`, `RIFE_DIRECTML`, `VSYNC_JITTER_WAIT`, `PERF_DIAGNOSTICS`.
- Issue: [#269](https://github.com/Likely7/Veyra-NRVideo/issues/269), [#537](https://github.com/Likely7/Veyra-NRVideo/issues/537), [#208](https://github.com/Likely7/Veyra-NRVideo/issues/208), [#152](https://github.com/Likely7/Veyra-NRVideo/issues/152), [#126](https://github.com/Likely7/Veyra-NRVideo/issues/126), [#163](https://github.com/Likely7/Veyra-NRVideo/issues/163), [#338](https://github.com/Likely7/Veyra-NRVideo/issues/338), [#145](https://github.com/Likely7/Veyra-NRVideo/issues/145).

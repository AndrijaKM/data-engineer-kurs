# Medallion tok obrade podataka za sistem dostave BrzaKorpa

Ovaj dokument opisuje plan Medallion arhitekture (Bronze → Silver → Gold) za obradu podataka
o dostavama e-commerce firme **BrzaKorpa** (januar 2024, pet gradova Srbije, iznosi u dinarima).

Izvorni skup je neureejen: sadrži 100.400 redova dostava (od toga 400 duplikata) i poznate
greške koje se čiste kroz slojeve. Cilj toka je pouzdana, očišćena i agregirana tabela za
poslovne analize.

## Bronze sloj (sirovi podaci)

Bronze sloj čuva podatke **onakvima kakvi stižu**, bez ikakvog čišćenja, da bismo uvek mogli da
se vratimo na original.

### Odakle se preuzimaju izvorni podaci

Podaci se učitavaju iz Unity Catalog volumena `/Volumes/workspace/source/sirovi_fajlovi/`:

| Izvor | Sadržaj |
|---|---|
| `dostave.csv` / `dnevno/dostave_2024-01-DD.csv` | sve dostave (100.400 redova, 400 duplikata); dnevni fajlovi su isti podaci podeljeni po danu, sa ~1.000 kasnih dostava koje stižu tek u fajlu sledećeg dana |
| `zone_dostave_v2.csv` | šifarnik zona (druga verzija, 52 zone — uključuje Ledine) |
| `kurirske_sluzbe_v2.csv` | kurirske službe i obećano vreme dostave (Strela, Kompas; od 15. januara Kompas obećava 50 minuta) |
| `vreme_januar_2024.parquet` | satni vremenski podaci za pet gradova (Open-Meteo arhiva) |

Dnevni fajlovi se najbolje učitavaju streamovanjem (Auto Loader), jer kurirske službe šalju
nov fajl svakog dana.

### Dodatne kolone koje se dodaju prilikom učitavanja

Sve izvorne kolone u Bronze sloju ostaju tipa **string** (kakve stižu), a dodaju se tehničke kolone:

| Kolona | Namena |
|---|---|
| `ucitano_u` | vreme učitavanja zapisa u Bronze (kontrola svežine i redošenja) |
| `izvorni_fajl` | ime fajla iz kog je red učitan (omogućuje „replay" dnevne isporuke i otkrivanje duplikata između fajlova) |
| `_rescued_data` | kolona Auto Loader-a sa delovima reda koji nisu uspeli da se parsiraju (za CSV sa nepravilnim formatom) |

Ove kolone **ne menjaju** poslovne podatke — one samo opisuju sam čin učitavanja.

## Silver sloj (čišćenje i transformacija)

Silver sloj sadrži jedan očišćen, tipiziran red po svakoj dostavi. Pravila koja se primenjuju:

### Pravila čišćenja

1. **Deduplikacija po `delivery_id`** — uklanja se 400 tačnih kopija reda (duplikat je uvek u istom fajlu kao original).
2. **Konverzija tipova** — sve kolone se iz stringa prevode u prave tipove: `delivery_id`, `courier_id`, `package_count` → INT; `delivery_distance`, `delivery_fee`, `handling_fee`, `extra_fee`, `order_value` → DECIMAL; `pickup_datetime`, `dropoff_datetime` → TIMESTAMP.
3. **`package_count` prazno** → vrednost se postavlja na NULL (podatak nepotpun, ali red inače valjan).
4. **`package_count` = 0** → red se odbacuje (dostava bez paketa nema smisla).
5. **`delivery_distance` = 0 ili apsurdno velika (stotine km)** → red se odbacuje (netačna geolokacija).
6. **`delivery_fee` negativna** → vrednost se postavlja na NULL (iznos nepouzdan, red se ne odbacuje jer su ostale kolone ispravne).
7. **`dropoff_datetime` pre `pickup_datetime`** → red se odbacuje (nemoguć vremenski redosled).
8. **`delivery_fee` = 0 je legitimna** vrednost za porudžbine od 10.000 dinara naviše — ne sme da se tretira kao greška.

Svaki red u izvoru ima **tačno jednu** grešku, pa se pravila primenjuju nezavisno.
Po ovim pravilima od 100.400 redova ostaje oko **96.700 validnih dostava**.

### Pravila transformacije i obogaćivanja

* Dekodiranje šifara: `courier_id` (1 = Strela, 2 = Kompas), `payment_type` (1 = kartica, 2 = pouzeće, 3 = ostalo).
* Pridruživanje šifarnika: zone dostave iz `zone_dostave_v2` (52 zone) i kurirske službe iz `kurirske_sluzbe_v2` — **važi verzija prema datumu dostave** (obecanje od 15. januara).
* Izvedene kolone: `trajanje_dostave_min` (razlika dropoff − pickup), `datum_dostave`, `sat_preuzimanja`, oznaka noćne dostave.
* Pridruživanje vremenskih podataka: satna merenja (temperatura, padavine, sneg) agregiraju se na nivo dana i grada i spajaju se sa dostavama.

## Gold sloj (poslovne tabele)

Gold sloj sadrži agregirane tabele spremne za izveštaje i dashboard.

### Tabela 1: `dostave_grad_dan`

| Šta sadrži | Primeri kolona |
|---|---|
| Sve dostave agregirane po gradu i danu | `datum`, `grad`, `broj_dostava`, `prosecna_vrednost_porudzbine`, `ukupan_prihod_dostave`, `prosecno_trajanje_min`, `prosecna_distanca_km`, `prosek_temperatura`, `padavine_mm`, `sneg_cm` |

**Poslovno pitanje:** *„Kako se obim dostava i prihod po gradovima menjaju iz dana u dan tokom januara, i da li sneg ili hladnoća u nekom gradu smanjuju obim dostava?"*

### Tabela 2: `ucinak_kurira_dan`

| Šta sadrži | Primeri kolona |
|---|---|
| Performanse kurirskih službi po danu | `datum`, `kurirska_sluzba`, `obecano_vreme_min`, `broj_dostava`, `prosecno_trajanje_min`, `medijana_trajanja_min`, `procenat_dostava_unutar_obecanja`, `prosecno_kasnjenje_min` |

**Poslovno pitanje:** *„Da li Strela i Kompas ispunjavaju obećano vreme dostave, i da li je pouzdanost Kompasa porasla nakon nove obaveze od 15. januara (50 minuta)?"*

## Granularnost Gold tabela

### `dostave_grad_dan`

* **Jedan red = jedan dan u jednom gradu** (31 dan × 5 gradova = najviše 155 redova).
* **Zašto ova granularnost:** pitanje se odnosi na dnevne trendove po gradu, pa ne treba čuvati svaku dostavu posebno; tabela ostaje mala, brza i laka za čitanje na grafiku.
* **Agregiranje:** lako se agregira naviše — na nivo nedelje ili celog meseca (ponovno grupisanje po datumu), i na nivo cele firme (zbir po svim gradovima). Nije moguće agregirati **naniže** (na pojedinačnu dostavu ili kurira) — za to se ide nazad u Silver.
* **Povezivanje:** granularnost dan + grad poklapa se sa satnim vremenskim podacima agregiranim na dan i grad, pa se vremenski podaci pridružuju bez dupliranja. Joinuje se i sa šifarnikom zona (grad → zone) kada treba raščlaniti grad po zonama.

### `ucinak_kurira_dan`

* **Jedan red = jedna kurirska služba za jedan dan** (2 kurira × 31 dan = najviše 62 reda).
* **Zašto ova granularnost:** pitanje poredi kurire i prati promenu kroz vreme, pa je dan prirodna jedinica (obecanje se menja na razini dana — 15. januar), a dodavanje grada ili zone bi tabelu suviše isitnilo za ovako mali broj kurira.
* **Agregiranje:** agregira se na nivo kurira za ceo mesec (pr. „procenat ispunjenih obecanja u januaru"), ali i na nivo nedelje za brže uočavanje trenda. Ne može da se raščlani na pojedinačnu dostavu — za analizu kašnjenja po dostavi koristi se Silver.
* **Povezivanje:** `kurirska_sluzba` se direktno joinuje sa šifarnikom `kurirske_sluzbe_v2` (obecano vreme po datumu), a preko kolone `datum` može da se spoji i sa `dostave_grad_dan` radi poređenja sa dnevnim vremenom.

## Pregled toka

```
/Volumes/workspace/source/sirovi_fajlovi   (sirovi CSV/Parquet)
              │
              ▼
Bronze  – učitano kakvo jeste (string) + ucitano_u, izvorni_fajl, _rescued_data
              │
              ▼
Silver  – dedup, tipovi, čišćenje, dekodiranje šifara, izvedene kolone, vreme
              │  (od 100.400 redova → ≈ 96.700 dostava)
              ▼
Gold    – dostave_grad_dan, ucinak_kurira_dan  (agregati za izveštaje)
```

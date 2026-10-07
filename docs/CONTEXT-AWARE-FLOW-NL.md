# Context-bewuste flow voor Cupria: van losse geometrie naar een bord met stappen

Plan en ontwerp, oktober 2026. Epic: [#139](https://github.com/Tom-Michiels/Cupria/issues/139).

## 1. Het probleem

Cupria kijkt nu naar losse lagen en losse paden. Een Gerber-bestand is een laag, een boorbestand is een laag, en elke bewerking (isoleren, clearen, boren, uitsnijden) werkt op zijn eigen laag zonder te weten wat de andere doen. In de praktijk horen die bij elkaar:

- **Dubbel werk.** Clearing frees het hele kale gebied, ook waar daarna een gat doorheen wordt gefreesd. In het voorbeeldbord (LED badge) ligt 32 mm² (4 %) van het clearing-gebied precies op de vier montagegaten van Ø3,2 mm. Dat koper wordt eerst weggefreesd en daarna met het hele materiaal weggeboord.
- **Geen kennis van de herkomst.** KiCad levert een vaste set bestanden met een vaste betekenis (F.Cu, Edge.Cuts, PTH, NPTH, F.Mask…). Cupria raadt dat nu per bestand, en behandelt maskerlagen als “negeren”.
- **Eén platte lijst.** Alle stappen zitten in één lijst en worden één programma. Een tweede opspanning na het aanbrengen van het soldeermasker (pads weer vrijmaken) kan niet.

Gemeten op het voorbeeld: clearing-gebied 780 mm², gatvoetafdruk 45 mm², overlap 32 mm² (4,1 %), alle vier de Ø3,2-gaten liggen in het gebied dat clearing eerst frees.

## 2. Uitgangspunten

0. **Eén programma, één keer starten.** Het doel is dat je één NC-programma naar de Carvera brengt, het één keer start en alleen nog gereedschappen wisselt, niet meerdere bestanden laadt. Dat geldt voor de hele job, ook voor de stap na het soldeermasker.

1. **Een bord, geen losse bestanden.** Een KiCad-set wordt als geheel herkend (rollen, PTH/NPTH, dikte, koperzijde).
2. **Bewerkingen horen bij een fase en een groep.** Fase = opspanning (vóór / na soldeermasker). Groep = logische bewerking (koper, gaten, contour, masker).
3. **Elke stap kent zijn context.** Als een latere stap materiaal helemaal verwijdert, doet een eerdere stap daar geen werk. Het is zichtbaar wat dat bespaart, en uit te zetten.
4. **Eén klik voor het standaardgeval, alles blijft aanpasbaar.** “Plan alle toolpaden” maakt de hele job. Wie iets verandert, verliest dat niet bij opnieuw plannen.
5. **Visueel en kort.** De bestaande iconen, chips en ⓘ-uitleg blijven de basis; geen extra tekstblokken.

## 3. Mentaal model

```
Bord (BoardInfo)               naam · koperzijde · dikte · bestanden met rol
 └─ Fase (JobStage)            ① Bewerken (vóór masker)   ② Na soldeermasker
     └─ Groep (JobGroup)       Koper · Gaten · Contour · Masker
         └─ Stap (JobStep)     operatie · laag · frees · diepte · opties
```

| Groep | Operaties | Standaardfase |
|---|---|---|
| Koper | isoleren (V-bit) → clearen (corn bit) | ① |
| Gaten | boren / frezen per maat, PTH en NPTH, slots | ① |
| Contour | uitsnijden (met tabs), altijd laatst in zijn fase | ① |
| Masker | maskeropeningen (maskerfrees, ondiep) | ② |

De fase en groep zijn afgeleid of optioneel opgeslagen (oude projecten openen ongewijzigd). Een stap kan naar de andere fase worden verplaatst, bijvoorbeeld de contour naar fase ②.

## 4. Hoe KiCad zijn bestanden maakt

| Bestand (KiCad 6+) | KiCad 5 / Protel | Rol | X2 `FileFunction` |
|---|---|---|---|
| `proj-F_Cu.gbr` | `.gtl` | koper boven | `Copper,L1,Top` |
| `proj-B_Cu.gbr` | `.gbl` | koper onder | `Copper,L2,Bot` |
| `proj-In1_Cu.gbr` | `.g1` | binnenlaag (niet te frezen) | `Copper,L2,Inr` |
| `proj-Edge_Cuts.gbr` | `.gm1` | contour | `Profile,NP` |
| `proj-F_Mask.gbr` | `.gts` | soldeermasker (openingen) | `Soldermask,Top` |
| `proj-F_Silkscreen.gbr` | `.gto` | opdruk | `Legend,Top` |
| `proj-F_Paste.gbr` | `.gtp` | pasta | `Paste,Top` |
| `proj-PTH.drl` | `.drl` | gaten met koper | `Plated,1,2,PTH` |
| `proj-NPTH.drl` | `-NPTH.drl` | gaten zonder koper (montage) | `NonPlated,1,2,NPTH` |
| `proj-job.gbrjob` | idem | JSON: dikte, afmetingen, lagen | — |

Aanvullend: `-drl_map`, `.pos`, `.rpt`, `.d356` zijn geen freesgeometrie en worden gemeld, niet gebruikt. KiCad plot ook ovale gaten als slots in het boorbestand; de bestaande Excellon-parser leest die. De volgorde van herkenning: X2-attribuut, dan bestandsnaam (KiCad en EasyEDA), dan inhoud.

## 5. Contextregels (één plek: `ProcessContext`)

| Regel | Effect |
|---|---|
| Doorsneden | Wat gaten, slots en binnencontouren helemaal verwijderen, wordt niet nog eens geclear’d. Standaard aan, per stap uit te zetten. |
| Gat in groter gat | Een boorgat dat binnen een groter gefreesd gat of slot valt, wordt overgeslagen. |
| Volgorde | Isoleren → clearen → gaten → contour; masker in fase ②. Afwijkingen geven een waarschuwing, geen blokkade. |
| Gereedschap | V-bit voor isolatie, corn bit voor clearing, gaten en contour, boor bij exacte maat, maskerfrees voor maskeropeningen. Ontbrekend gereedschap wordt genoemd met de oplossing. |
| PTH / NPTH | NPTH-gaten liggen in kaal gebied en doen mee in de doorsneden-regel. PTH-gaten liggen op pads. |
| Dikte | Doorsneden gebruiken de dikte uit `.gbrjob` als die er is. |

Elke stap meldt wat de context bespaarde (oppervlak, geschatte minuten), zodat de gebruiker ziet dat Cupria nadenkt.

## 6. Standaardplan voor een KiCad-bord

**Fase ① Bewerken (vóór masker)**
1. Koper: isoleer F.Cu (V-bit, 2 gangen), clear F.Cu binnen de contour (zonder gatvoetafdrukken).
2. Gaten: één stap per diameter; boren bij exacte maat, anders frezen; slots frezen. PTH en NPTH onderscheiden.
3. Contour: uitsnijden met tabs, laatste stap van de fase.

**Fase ② Na soldeermasker**
4. Maskeropeningen uit F.Mask (anders uit de pads), maskerfrees, ondiep.

**Eén programma met een pauze voor het masker.** Standaard staat alles in één bestand (`00_complete_job.nc`). Op de grens tussen fase ① en ② komt een blok met een duidelijke opmerking (“PAUSE FOR SOLDER MASK…”), gevolgd door de verplichte `M6` van het volgende gereedschap (de maskerfrees). De Carvera wacht dan tot de operator bevestigt voordat hij het gereedschap opmeet. Op dat moment breng je het masker aan en laat je het uitharden, zonder het bord te verplaatsen (zelfde werknul), en je bevestigt pas daarna de wissel. Z wordt opnieuw gemeten op het masker.

Dit werkt alleen als het eerste gereedschap van fase ② verschilt van het laatste van fase ①; anders zou de controller niet pauzeren. Cupria blokkeert dan de gecombineerde export met uitleg. “Eén programma per fase” en “één bestand per stap” blijven beschikbaar voor wie het bord tussendoor verwijdert.

Nog niet bevestigd op een echte machine: waar de spil staat tijdens de wissel (toegankelijkheid van het bord) en hoe lang de controller wacht. Eerst op afval proberen.

## 7. Flow voor de gebruiker

1. **Importeer** een KiCad-map, zip of meerdere bestanden. Cupria herkent het bord.
2. De kaart **“Bord herkend”** toont naam, grootte, dikte, koperzijde, lagen met rolchips en gaten per maat (PTH/NPTH). Eén grote knop: **Plan alle toolpaden**.
3. De **Job-pagina** toont ① Bewerken en ② Na masker, met per groep (Koper, Gaten, Contour, Masker) een kaart met stappen en contextchips (“slaat 4 gaten over · −0,4 min”).
4. **Export** toont één programma met de tijdlijn T2 → T3 → ⏸ masker → T5, het aantal wissels, de totale tijd en de instructie voor de pauze. Daarnaast kan worden gekozen voor één programma per fase of per stap.
5. Alles is te verfijnen. **Opnieuw plannen** laat handmatige stappen en wijzigingen staan.

## 8. Aannames en stand van zaken

Gebouwd (core): bordmodel en KiCad-herkenning (#140), import van map, zip of meerdere bestanden (#141), fases en één programma met pauze (#142), doorsneden-regel (#143), maskeropeningen (#144), planner v2 (#145) en opnieuw plannen zonder handwerk te verliezen (#146). Het ingebouwde voorbeeldbord (LED badge) is nu een echte KiCad-set die door dezelfde import gaat als een bord van de gebruiker (`ExampleBoard.files()` en `BoardSetImporter.load(files:name:)`); een kopie staat in `examples/kicad-led-badge/` en wordt met `scripts/make-kicad-example.sh` gegenereerd en door een test actueel gehouden (#150). De Nederlandse stappen staan in [CARVERA-AIR-QUICKSTART-NL.md](CARVERA-AIR-QUICKSTART-NL.md).

Nog in de GUI-issues: de kaart “Bord herkend” en de knop Plan alle toolpaths (#147), de Job-pagina per fase en groep (#148) en Export per fase (#149).

Later: dubbelzijdige borden met flip en registratie ([#151](https://github.com/Tom-Michiels/Cupria/issues/151)) en rechtstreeks uploaden en starten vanuit Cupria ([#153](https://github.com/Tom-Michiels/Cupria/issues/153)). Het pauzegedrag en de maskerdiepte zijn nog niet op een echte machine geprobeerd.

Uitgangspunten:

- De contour hoort standaard in fase ① met tabs, zodat het bord in de stock blijft voor fase ②. Naar fase ② verplaatsen kan per stap.
- Plan alle toolpaden wordt na import aangeboden, niet automatisch uitgevoerd. Het is ongedaan te maken.
- Eén programma voor de hele job is de standaard; het masker gaat tijdens de toolwissel-pauze (uploaden en starten: #153, later).
- Alleen één koperzijde per keer (dubbelzijdig: #151, later).
- Silkscreen en pasta blijven buiten de freesgeometrie; ze worden herkend en getoond.
- Maskeropeningen gebruiken een ondiepe frees met instelbare diepte; de juiste diepte hangt van het masker af en moet op afval worden getest.

## 9. Issues

| Onderdeel | Issue |
|---|---|
| Bordmodel en KiCad-herkenning (core) | [#140](https://github.com/Tom-Michiels/Cupria/issues/140) |
| Importeer een heel bord: map, zip, meerdere bestanden | [#141](https://github.com/Tom-Michiels/Cupria/issues/141) |
| Fases en groepen, één NC-programma per fase (core) | [#142](https://github.com/Tom-Michiels/Cupria/issues/142) |
| Contextbewuste bewerkingen (core) | [#143](https://github.com/Tom-Michiels/Cupria/issues/143) |
| Maskeropeningen na het soldeermasker (core) | [#144](https://github.com/Tom-Michiels/Cupria/issues/144) |
| Planner v2: alles plannen voor een KiCad-bord (core) | [#145](https://github.com/Tom-Michiels/Cupria/issues/145) |
| Opnieuw plannen behoudt handmatige stappen | [#146](https://github.com/Tom-Michiels/Cupria/issues/146) |
| GUI: “Bord herkend” en één-klik plan | [#147](https://github.com/Tom-Michiels/Cupria/issues/147) |
| GUI: Job-pagina per fase en groep | [#148](https://github.com/Tom-Michiels/Cupria/issues/148) |
| GUI: Export per fase | [#149](https://github.com/Tom-Michiels/Cupria/issues/149) |
| Voorbeeldbord als KiCad-export en documentatie | [#150](https://github.com/Tom-Michiels/Cupria/issues/150) |
| Later: dubbelzijdige borden | [#151](https://github.com/Tom-Michiels/Cupria/issues/151) |
| Later: uploaden en starten vanuit Cupria | [#153](https://github.com/Tom-Michiels/Cupria/issues/153) |

Volgorde van uitvoering: #140 → (#141, #142, #143, #144 parallel waar mogelijk) → #145 → #146 → (#147, #148, #149) → #150.

## 10. Testplan

- Eenheidstests per core-issue (herkenning met KiCad 5/6/7/8-namen, Protel, EasyEDA en `.gbrjob`; fasen en bestandsnamen; doorsneden-regel; maskeropeningen; planner met opties; opnieuw plannen).
- Een KiCad-achtige fixture-set in de repo waarmee import → herkenning → plan → twee fase-programma’s end-to-end wordt getest.
- Off-screen renders (`scripts/render-gui-snapshots.sh`) voor elke GUI-wijziging.
- Niet gedaan: interactief doorklikken en frezen op een echte machine; de NC-uitvoer en maskerdiepte moeten eerst op afvalmateriaal worden geprobeerd.

## 11. Resultaat (oktober 2026)

Alle onderdelen behalve #151 (dubbelzijdig) en #153 (uploaden vanuit Cupria) zijn gebouwd. Renders van `scripts/render-gui-snapshots.sh` met het voorbeeld “LED badge”, dat nu een echte KiCad-set is (`examples/kicad-led-badge/`):

| Bord herkend en laaglijst | Plan-opties met voorbeeld van wijzigingen |
|---|---|
| ![Werkruimte](images/flow-2026-10/workspace.png) | ![Plan-opties](images/flow-2026-10/plan-options.png) |

| Job per fase en groep | Export: één programma met pauze voor het masker |
|---|---|
| ![Job](images/flow-2026-10/fabrication-3.png) | ![Export](images/flow-2026-10/fabrication-6.png) |

Wat dit voorbeeld laat zien:

- Cupria herkent de bestanden als één bord (F.Cu, Edge.Cuts, PTH, NPTH, F.Mask) met dikte 1,6 mm uit de `.gbrjob`.
- **Plan alle toolpaden** maakt zeven stappen in twee fasen: isoleren, clearen, gaten per maat (PTH en NPTH), contour met tabs, en maskeropeningen na het masker.
- Clearing slaat de vier montagegaten over: “Skips 4 holes · −0,5 min”.
- Maskeropeningen komen uit F.Mask (alleen de pads): 4,4 minuten. Zonder maskerlaag worden alleen geflashte pads gebruikt; anders blijft de maskerfase weg met een waarschuwing.
- Eén programma `00_complete_job.nc`, totaal 21,5 minuten, twee wissels (T2 → T3 → ⏸ masker → T5).

Niet getest: interactief doorklikken, en het frezen op een echte Carvera. De pauze op de fasegrens en de diepte van de maskeropeningen moeten eerst op afvalmateriaal worden geprobeerd.

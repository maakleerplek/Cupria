# PCB-CAM-software: analyse en ontwerprichting voor Cupria

Oktober 2026. Doel: begrijpen hoe bestaande software een PCB van Gerber tot gefreesde print brengt, de beste ideeën combineren en Cupria intuïtiever en grafischer maken — vooral voor de Makera Carvera Air (geen automatische gereedschapswisselaar).

Bronnen staan inline. Waar een leverancierspagina niet leesbaar was, is dat vermeld als *secundair* (derde-partij-uitleg of samenvatting).

## 1. Landschap in één oogopslag

| Software | Type | Flow | Meerdere frezen | Wat werkt goed | Wat frustreert |
|---|---|---|---|---|---|
| **Bantam Tools** (Othermill) | Geïntegreerd PCB-frezen | Bestand neerzetten → materiaal/frees → preview → Cut | Eén job; machine pauzeert, vraagt wissel, meet zelf de lengte | Rode markering op het bord waar de frees te groot is; geleide “Change tool → Locate tool” | Debris onder het bord geeft foute hoogte; ovale slots uit KiCad ([DigiKey](https://forum.digikey.com/t/pcb-milling-tips/2563), *secundair*) |
| **MakeraCAM** (PCB-modus) | Algemene CAM met PCB-import | Stock → Import PCB → 2D-pocket/drill/contour → simulatie → één G-codebestand | Eén `.nc` met `M6 Tn`; Controller toont popup per wissel | Tool-wisselvlag op de tijdlijn van de controller, 3D-viewer ([CHANGELOG](https://github.com/Carvera-Community/Carvera_Controller/blob/main/CHANGELOG.md)) | Isolatie handmatig als pocket opbouwen; tutorials zwijgen over handmatige wissel ([MakeraCAM tutorials](https://wiki.makera.com/en/software/MakeraCAM_tutorials)) |
| **FlatCAM / Evo** | Open-source PCB-CAM | Objectboom → isolatie/cutout/drill-objecten → CNC-job per object → export | Per job; optionele toolchange | Volledige controle, veel tools | Lange keten van menu-acties, veel tekstvelden ([manual](https://www.flatcam.org/manual/iso.html)) |
| **CopperCAM** | Commerciële PCB-CAM | Import → sporen → contouren → postprocessor | Drie boorstrategieën (één frees, beperkte set, exacte maten) | Slimme boorstrategieën ([manual](https://es.scribd.com/document/59969168/Copper-Cam), *secundair*) | Traag op complexe borden (*secundair*) |
| **LPKF CircuitPro** | Industrieel | Sjabloon → import → wizard → magazijncheck → machine | Magazijn wordt vóóraf gecontroleerd | Process Planning Wizard; layer-mapping bij import ([LPKF](https://app.lpkfusa.com/products/pcb_prototyping/software/circuitpro_pm)) | Duur, gesloten |
| **pcb2gcode** | CLI | Config → één bestand per stap | Aparte bestanden | Reproduceerbaar | Dubbele M6-prompts, toolchange naar Z0 ([forum](https://community.carbide3d.com/t/getting-started-with-pcb-milling/4131)) |
| **Carbide Copper** | Web-app | Stock → Gerber/Excellon → outline-vinkje → preview → zip | Eén bestand per bewerking | Eén pagina, weinig keuzes ([manual](https://copper.carbide3d.com/manual.html)) | Geen machine-begeleiding; vage importfouten |
| **Carbide Create / Motion** | Hobby-CAM + sender | Toolpaths met uniek T-nummer → simulatie → Motion | Met BitSetter één bestand; zonder: bestand per frees en Z opnieuw nullen | Prompt bij M6 | Stille stop zonder melding; prompts die niet afgaan ([forum](https://community.carbide3d.com/t/shouldnt-carbide-motion-pause-and-tell-me-to-change-bits-when-necessary/24000)) |
| **Fusion 360** | Professionele CAM | Setup → operatieboom → simulatie | Tool library per operatie | Setup/simulatie-structuur | Geen PCB-sjabloon; isolatie handmatig ([forum](https://forums.autodesk.com/t5/fusion-manufacture-forum/pcb-milling-slotting-in-3d-pocket-operation/m-p/10127481)) |
| **MIT mods** | Webdataflow | PNG → standaardwaarden → calculate | n.v.t. | Nul beslissingen bij eerste run ([voorbeeld](https://fabacademy.org/2026/labs/puebla/students/rodrigo-zarate/assignments/week08.html)) | Weinig controle |
| **Candle / bCNC / UGS** | Senders | Verbinden → nullen → (hoogtekaart) → sturen | bCNC-macro bij M6; anderen: bestand per frees | Hoogtekaart in kleur | Kaart geprobed maar niet toegepast ([SainSmart](https://docs.sainsmart.com/article/kj4xzak19j-how-to-utilize-height-mapping-in-candle)) |
| **Slicers** (Bambu, Orca, Prusa) | 3D-print | Prepare → **Slice** → Preview → Print | n.v.t. | Eén primaire knop; legende per featuretype met tijd; laag-schuif; presets; Simple/Advanced/Expert ([Bambu](https://wiki.bambulab.com/en/software/bambu-studio/view-slicing-information), [Prusa](https://help.prusa3d.com/article/simple-advanced-expert-modes_1765)) | Modale waarschuwingen |
| **JLCPCB / KiCad** | Fab-viewers | Zip uploaden → lagen automatisch herkend | n.v.t. | Rol uit extensie/naam; Gerber X2 `%TF.FileFunction` ([JLCPCB](https://jlcpcb.com/help/article/suggested-naming-patterns), [KiCad](https://docs.kicad.org/doxygen/classX2__ATTRIBUTE__FILEFUNCTION.html)) | — |

**Kernobservatie.** Beginners gebruiken vandaag drie à vier programma’s (EDA → FlatCAM → Candle/UGS → soms Inkscape) en verliezen tijd en veiligheid aan de overdrachten ([Snapmaker-forum](https://forum.snapmaker.com/t/pcb-milling-gerber-to-gcode/7278)). De beste ervaringen (Bantam, slicers, mods) hebben **één primaire handeling**, **goede standaardwaarden** en **visuele feedback op het bord**.

## 2. Hoe de Carvera Air een gereedschapswissel uitvoert

Geverifieerd in de firmwarebron ([ATCHandler.cpp](https://raw.githubusercontent.com/MakeraInc/CarveraFirmware/master/src/modules/tools/atc/ATCHandler.cpp)) en de community-documentatie ([M6](https://github.com/Carvera-Community/docs/blob/main/firmware/supported-commands/mcodes/tool-change.md), [TLO](https://github.com/Carvera-Community/docs/blob/main/firmware/supported-commands/mcodes/tool-offset-management.md)):

1. `M6 Tn` **weigert** als de spindel draait → vóór elke wissel `M5`.
2. Z naar veilige hoogte, dan naar de wisselpositie; de controller toont “Please change the tool to: Tn” (popup, *Confirm*).
3. Na bevestiging meet de machine de nieuwe frees op de vaste tool-setter (`G38.6`) en slaat de lengtecorrectie op (`M493.1/.2`).
4. `M6 Tn` met het **al actieve** T-nummer doet niets. Elk fysiek gereedschap moet dus een **uniek** T-nummer hebben. `T0` is de draadloze probe, geen frees.

Daaruit volgt een eenvoudig, veilig bestand: één `.nc` met per frees `M5` → commentaarregel met wat er gemonteerd moet worden → `M6 Tn` → `M3 S…` → bewerkingen, en `M30` op het einde. Niet geverifieerd: hoe auto-leveling over meerdere wissels heen werkt — test op afvalmateriaal.

## 3. Wat Cupria vandaag doet (review via off-screen renders)

Gerenderd met `scripts/render-gui-snapshots.sh` (voorbeeldbord, Carvera Air-recept, geplande job).

- **Drie overlappende flows.** Zijbalk “01/02/03 Manufacturing”, de Workflow-gids en de zes pagina’s van Fabrication. Inspector en Fabrication hebben elk een eigen manier om toolpaths en G-code te maken, met andere namen (“Isolation routing” vs “Isolate copper”).
- **Veel tekst.** Elke pagina begint met een titel en een uitleg­zin; lange grijze paragrafen (tot >200 tekens) staan tussen de velden. Pickers tonen soms ruwe namen (`endMill`, `vBit`).
- **Jobstappen zijn hoge formulieren.** Elke stap toont alle velden; vier stappen vullen meerdere schermen.
- **Export is een lijst met tekst.** Zeven genummerde instructies, daarna bestandsnamen. Geen visueel overzicht van gereedschapsvolgorde, tijd per stap of aantal wissels.
- **Gecombineerd bestand bestaat, maar is verborgen en niet te kiezen.** `00_complete_job.nc` verschijnt alleen bij M6-profielen, bevat alle stappen, en wordt samen met de losse bestanden geschreven terwijl SETUP.txt zegt “nooit beide”. Elke stap herhaalt zijn eigen preambule (`(Cupria - GRBL)`, `G21`, `G90`…) ook voor een Carvera; aan het einde staat `M5` dubbel en ontbreekt `M30`.
- **Laagrollen** staan in een ingeklapte lijst met tekstpickers; X2-metadata wordt niet gebruikt.

## 4. Gecombineerde ontwerprichting

| # | Idee | Komt van | Toepassing in Cupria | Issue |
|---|---|---|---|---|
| 1 | **Eén primaire flow met statusbalk** | Slicers, LPKF-wizard | Fabrication wordt een stappenbalk *Bord → Frezen → Job → Export* met per stap een statusicoon (✓ klaar, ! waarschuwing, ✕ blokkerend). Controles en Artwork worden secundaire tabbladen. | #107 |
| 2 | **Lagen automatisch herkennen, als gekleurde chips** | JLCPCB, KiCad X2 | Rol eerst uit Gerber X2 `FileFunction`, dan uit naam/extensie. Elke laag krijgt een icoon + kleur; één klik wijzigt de rol. | #108 |
| 3 | **Visuele gereedschapsbibliotheek** | Bantam, LPKF, Carbide | Kaarten met een getekend freesprofiel (V-bit, frees, corn, boor), T-nummer als badge, waarden als compacte chips. Duidelijke typenamen. | #109 |
| 4 | **Compacte jobstappen** | Fusion-operatieboom, slicer-processen | Eén regel per stap: bewerkingsicoon in de legendekleur, laag-, frees- en dieptechip, tijd. Details in een uitklapper. | #110 |
| 5 | **Preview als slicer-rapport** | Bambu/Orca | Legende per bewerking (kleur, frees, tijd, lengte), gereedschapstijdlijn “T2 → T3” met aantal wissels en totale tijd. | #106 |
| 6 | **Minder tekst, info bereikbaar** | Slicer Simple/Advanced, macOS-HIG | Uitleg verhuist naar ⓘ-popovers en tooltips; zichtbare tekst wordt kort en feitelijk. | #111, #115 |
| 7 | **Waarschuwingen inline** | Bantam (rood op bord), slicers | Readiness-bevindingen als badges op de stappenbalk en de betrokken stap, niet als tekstblok. | #107 |
| 8 | **Zelf kiezen wat in één `.nc` komt** | MakeraCAM, Carbide | Op Export: vinkje per stap (bv. 1 koperlaag + boringen + uitsnijding), modus “één bestand met wissels” of “bestand per frees”. Alleen het gekozen formaat wordt geschreven. | #105 |
| 9 | **Carvera-dialect** | Firmwarebron, community-post | Eén preambule, per wissel `M5` + leesbaar commentaar + `M6 Tn` + `M3`, unieke T-nummers afgedwongen, `M30` aan het einde, geen GRBL-label. | #104 |
| 10 | **Gegroepeerde bewerkingen** | FlatCAM-objectboom vs slicer-sidebar | De 24 Inspector-bewerkingen in iconische groepen (Freesbanen, Boren, Bewerken, Transformeren). | #112 |
| 11 | **Consistente taal en namen** | — | Dezelfde bewerkingsnamen overal; Engelse UI zonder losse Nederlandse meldingen. | #113 |
| 12 | **Rustige werkruimte** | Slicers | Zijbalk-“01/02/03” vervangen door één duidelijke **Maak PCB**-knop; ontwikkelbadge naar About. | #114 |

Niet nu: rechtstreeks verzenden naar de machine (de controller blijft bewust alleen-lezen), toolpath-simulatie met materiaalverwijdering, Simple/Expert-modi.

Elk idee is een GitHub-issue (#104–#115) en wordt afzonderlijk geïmplementeerd en met een render gecontroleerd.

## 5. Resultaat (oktober 2026)

Alle twaalf ideeën zijn geïmplementeerd (#104–#115), samen met de off-screen snapshotmodus (#102) en een rijker voorbeeldbord (#131). Renders van `scripts/render-gui-snapshots.sh` met het voorbeeld “LED badge” en een gepland Carvera Air-recept:

| Werkruimte | Bord & rollen |
|---|---|
| ![Werkruimte](images/gui-2026-10/workspace.png) | ![Board](images/gui-2026-10/fabrication-1.png) |

| Frezen | Job |
|---|---|
| ![Frezen](images/gui-2026-10/fabrication-2.png) | ![Job](images/gui-2026-10/fabrication-3.png) |

| Export: één programma met gereedschapswissels | Controller |
|---|---|
| ![Export](images/gui-2026-10/fabrication-6.png) | ![Controller](images/gui-2026-10/controller.png) |

De 3D-machineweergave van de controller rendert niet in deze off-screen modus (Metal); `scripts/render-machine-preview.sh` toont die apart. De renders zijn geen interactieve GUI-test, en de NC-uitvoer is niet op een machine gefreesd.

# PCB voorbereiden voor Carvera Air

Cupria 0.3 is een CAM-preview: het genereert een samenhangend controllerpakket. Een echte machine wordt niet automatisch verbonden, gekalibreerd of gestart.

## Snelle route: van KiCad-map tot één programma

1. **Importeer** de KiCad-uitvoer: sleep de map of de zip met Gerber- en boorbestanden naar Cupria, of kies de map-importknop. Zonder eigen bord probeer je dit met `examples/kicad-led-badge/`. Cupria herkent de set als één bord (koper, contour, gaten met en zonder koper, soldeermasker, dikte).
2. **Controleer de kaart “Bord herkend”.** Staan naam, afmeting, dikte, koperzijde, de lagen en het aantal gaten per maat (met koper / zonder koper) goed? Klopt iets niet, pas dan de rol van die laag aan.
3. **Klik “Plan alle toolpaths”.** Cupria maakt de hele job: isoleren, koper wegfrezen binnen de contour, gaten, uitsnijden, en na het soldeermasker de maskeropeningen.
4. **Kies opties** als het anders moet: wel of niet clearen, gaten boren of frezen, aantal tabs, of de contour vóór of na het masker komt. Wat je zelf aanpast blijft staan als je opnieuw plant.
5. **Bekijk de Job per fase.** Fase 1 is bewerken (koper, gaten, contour); fase 2 is na het soldeermasker. Elke stap toont gereedschap en diepte, en wat Cupria heeft overgeslagen.
6. **Exporteer.** Je krijgt één programma, `00_complete_job.nc`. Laad het in Carvera Controller en start het één keer.
7. **Wissel gereedschap als de controller erom vraagt** (T2 graveerfrees, T3 corn-bit, daarna de maskerfrees T5).
8. **Bij de pauze voor het soldeermasker:** de controller wacht bij de gereedschapswissel naar de maskerfrees. Breng nu het soldeermasker aan en laat het uitharden, zonder het bord te verplaatsen: de werknul moet gelijk blijven. Bevestig pas daarna de wissel; Z wordt opnieuw gemeten op het masker.

Test de pauze en de maskerdiepte eerst op afvalmateriaal. Hoe de Carvera zich tijdens de wissel precies gedraagt (waar de spil staat, hoe lang hij wacht) en welke diepte bij jouw masker past, is niet op een echte machine bevestigd. De standaarddiepte van 0,05 mm is een startwaarde.

**Wat Cupria zelf overslaat.** Cupria kijkt naar het hele bord, niet naar losse lagen, en slaat werk over dat een latere stap toch weghaalt. Clearing laat bijvoorbeeld het koper liggen waar een gat of slot wordt gefreesd (op de LED badge: “slaat 4 gaten over”); een boorgat binnen een groter gefreesd gat wordt niet nog eens gemaakt. Elke stap toont wat dat bespaart; per stap uit te zetten met de optie “doorsneden overslaan”. De combinatie in één programma werkt alleen als de maskerfrees een ander gereedschap is dan het laatste gereedschap van fase 1; anders blokkeert Cupria de export en legt uit waarom. Dubbelzijdige borden en rechtstreeks uploaden naar de machine volgen later.

## Handmatige route

Zonder KiCad-set (losse koper-, Excellon- en contourbestanden) of voor meer controle:

1. Open de meegeleverde voorbeeldplaat (de LED badge, intern een KiCad-set) of importeer koper, Excellon en bordcontour. Open **Fabrication** met ⇧⌘P.
2. Kies **Start with Carvera Air PCB setup**. Controleer de standaardplaat van 150 × 100 mm, voer de gemeten dikte in en controleer de retracthoogte. De standaardoffset geeft de artwork 3 mm marge; dit is geen Carvera-anchorcommando.
3. Controleer **PCB layer roles**. Er hoort één bordcontour te zijn. Een maskerlaag (F.Mask) krijgt de rol Top solder mask en levert de maskeropeningen; silkscreen en hulplagen krijgen de rol Auxiliary. Bij meerdere koperzijden selecteer je in Job de zijde die nu wordt bewerkt.
4. Controleer in **Tools** de werkelijk aanwezige cutters. De bibliotheek begint met T2 0,2 mm/30° graveren, T3 0,8 mm corn, T4 0,8 mm boor en T5 maskerbewerking. T4 is een voorgestelde Cupria-toewijzing; het officiële Air-voorbeeld noemt T2/T3 en optioneel T5. Toolnummers zijn geen garantie over wat fysiek geladen is.
5. Kies in **Job** de koperlaag en **Plan complete PCB job**. De planner maakt isolatie, clearing, passende boor-/slotbewerkingen en een laatste contour. Het Air-recept freest geschikte gaten bij voorkeur met de aanwezige T3 corn-bit, zodat de voorbeeldplaat alleen T2 en T3 nodig heeft. Zet **Prefer milling holes with existing end mills** uit om passende boren voorrang te geven. Een ontbrekende cutter geeft een melding; gaten worden niet overgeslagen. Plan opnieuw als je de bronbestanden vervangt.
6. Pas waar nodig overlap, passen en holding tabs aan. Doorlopende gaten en contouren volgen standaard de gemeten stockdikte plus 0,1 mm doorloop. Graveren start op 0,1 mm. Die doorloop en de 5 mm retract zijn Cupria-startkeuzes, geen gemeten instellingen voor jouw opspanning.
7. Los de readiness-meldingen op. Gebruik **Checks** voor aanvullende geometrische controles en bekijk de stock-/baanpreview. **Validate and build job** toont ook het volledige snijbereik.
8. Exporteer een nieuwe jobmap. Standaard schrijft Cupria één programma, **00_complete_job.nc**, met alle ingeschakelde stappen en M6-wissels; laad dat in Carvera Controller. Kies je “bestand per stap”, dan krijg je alleen de genummerde bestanden, elk met hun eigen M6. `SETUP.txt` noemt precies de geschreven bestanden. De map bevat ook het project, tools, stappen en een gecontroleerd manifest.
9. Stel de echte werkcoördinaten, probe, Z-detectie en leveling in Carvera Controller in. Laat de controller het volledige snijbereik afdekken. Gebruik controller-leveling óf een in Cupria geïmporteerde hoogtekaart. Bij M6 volg je de handmatige Air-wissel- en calibratieprompts.

## Bronwaarden voor PCB's

| Gereedschap | rpm | XY mm/min | Inval mm/min | Diepte per gang |
|---|---:|---:|---:|---:|
| 0,2 mm / 30° metaalgraveerfrees | 12.000 | 500 | 200 | 0,1 mm |
| 0,8 mm corn | 12.000 | 500 | 300 | 0,3 mm |
| 0,8 mm boor | 10.000 | 1.000 | 200 | Makera: 1 mm; Cupria: conservatief 0,5 mm |
| 0,3 mm / 30° mask remover | 6.000 | 400 | 200 | 0,2 mm |

[Officiële Makera-tabel](https://wiki.makera.com/en/speeds-and-feeds), gecontroleerd op 6 oktober 2026. De snedediepte per gang is niet hetzelfde als de totale einddiepte. De V-bit-breedte groeit met de graveerdiepte. Controleer tool, plaat en opspanning; deze waarden zijn startwaarden, geen in Cupria gemeten freesresultaten.

De UV-maskerroute heeft in [Makera's voorbeeld](https://wiki.makera.com/en/Air/Manual/Air-LED-Light) een aparte applicatie-/uithardingsfase. Cupria voert die niet uit: het schrijft alleen de pauze en de maskeropeningen na die fase. Het aanbrengen en uitharden van het masker doe je zelf, tijdens de pauze.

## Meegeleverd bewijs

`examples/kicad-led-badge/` is de LED badge als echte KiCad-set (Gerber X2, PTH/NPTH, F.Mask, `.gbrjob`), bedoeld om slepen en mapimport te proberen; de bestanden worden gegenereerd en door een test actueel gehouden. `examples/carvera-air-sensor/` bevat een lokaal gegenereerd en geverifieerd voorbeeldpakket voor het sensorbord. `project.cupria` opent de complete opgeslagen setup. Het is een testfixture, geen reeds fysiek beproefd machineprogramma. De [analyse](USABILITY-20-NL.md) onderscheidt algoritmetests, GUI-acceptatie en hardwarevalidatie.

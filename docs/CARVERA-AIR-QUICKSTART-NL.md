# PCB voorbereiden voor Carvera Air

Cupria 0.3 is een CAM-preview: het genereert een samenhangend controllerpakket. Een echte machine wordt niet automatisch verbonden, gekalibreerd of gestart.

1. Open de meegeleverde voorbeeldplaat of importeer koper, Excellon en bordcontour. Open **Fabrication** met ⇧⌘P.
2. Kies **Start with Carvera Air PCB setup**. Controleer de standaardplaat van 150 × 100 mm, voer de gemeten dikte in en controleer de retracthoogte. De standaardoffset geeft de artwork 3 mm marge; dit is geen Carvera-anchorcommando.
3. Controleer **PCB layer roles**. Er hoort één bordcontour te zijn. Geef masker/silkscreen/hulplagen de rol Auxiliary. Bij meerdere koperzijden selecteer je in Job de zijde die nu wordt bewerkt.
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

De UV-maskerroute heeft in [Makera's voorbeeld](https://wiki.makera.com/en/Air/Manual/Air-LED-Light) een aparte applicatie-/uithardingsfase. Cupria voegt die niet stilzwijgend aan de gewone PCB-job toe.

## Meegeleverd bewijs

`examples/carvera-air-sensor/` bevat een lokaal gegenereerd en geverifieerd voorbeeldpakket voor het sensorbord. `project.cupria` opent de complete opgeslagen setup. Het is een testfixture, geen reeds fysiek beproefd machineprogramma. De [analyse](USABILITY-20-NL.md) onderscheidt algoritmetests, GUI-acceptatie en hardwarevalidatie.

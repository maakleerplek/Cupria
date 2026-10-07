# Lokale validatie van Cupria — 6 oktober 2026

## Resultaten

De suites zijn opnieuw uitgevoerd voor v0.5.0-preview (commit `114ad60`): na de bugfixronde (issues #36–#93) en de GUI- en CNC-ronde (issues #102–#131). De JSON-bestanden bevatten die laatste run.

| Controle | Resultaat | Bewijs |
|---|---|---|
| Bestaande regressiesuite op main (vóór deze ronde) | 128/128 checkfuncties geslaagd | Aanleiding voor gerichte uitbreiding, geen nieuwe fout in de bestaande suite |
| Uitgebreide debug-suite | 174/174 geslaagd (133 vóór de bugfixronde, 165 vóór de GUI-ronde) | [JSON](../audit/validation-2026-10-06/debug.json) |
| Geoptimaliseerde release-suite | 174/174 geslaagd | [JSON](../audit/validation-2026-10-06/release.json) |
| Afzonderlijke AddressSanitizer-build | 174/174 geslaagd; geen ASan-foutmeldingen | [JSON](../audit/validation-2026-10-06/address-sanitizer.json) |
| Native SceneKit-updatepad | 9/9 geslaagd | [JSON](../audit/validation-2026-10-06/scene.json) |
| Perspectief/boven/vooraanzicht | Gerenderd met het productie-machinemodel | `scripts/render-machine-preview.sh` |
| Native app | Debug- en releasebuild geslaagd (versie 0.5.0) | Swift 6 / macOS ARM64 |
| Distributiearchief | Verpakt voor v0.5.0-preview; uitgepakt, ad-hoc signature geldig, executable identiek aan de gebouwde `.app`; app start en sluit af | SHA256 hieronder |
| XCTest | Niet uitgevoerd | Alleen Command Line Tools geselecteerd; standalone runner gebruikt dezelfde testfuncties |
| Interactieve GUI | Niet uitgevoerd; wel off-screen renders van alle schermen (`scripts/render-gui-snapshots.sh`) | Mac vergrendeld tijdens beide rondes; renders zijn een visuele controle, geen interactietest |
| Fysieke CNC / controllerfirmware | Niet uitgevoerd | TCP-loopback en USB-pseudo-terminal; geen machine aangesloten of bewogen |
| GitHub Actions | Uitgeschakeld | Alle builds en checks lokaal |

Eén van de 174 functies schrijft alleen referentiefixtures wanneer de optionele exportvariabele is ingesteld. De andere 173 controleren gedrag. De 9 SceneKit-checks zijn aanvullende componenttests, geen muis-/toetsenbordtest van de volledige SwiftUI-interface. AddressSanitizer heeft de uitgevoerde paden gecontroleerd; dit bewijst geen afwezigheid van alle mogelijke geheugenfouten.

Getest distributiearchief `Cupria-macOS-arm64.zip` (v0.5.0-preview):

```text
8fc74b505b571dd62345f1bea61dcf37dc372c0a5a8fedda13f117035376aaba
```

Eerdere archieven: v0.4.0-preview `70dd29f1ee639a120c24a663cb955d34b8736899bff40028e27f289f482e3eb7`; eerste ronde `8e2e2803232b39822db4d5bb5358d00e37b86c600c182ef79b600d0af3f31f63`.

De executable in de ZIP is vergeleken met de ondertekende executable in `Cupria.app`. De ruwe Swift-build wijkt door de latere bundle-ondertekening af en is daarvoor geen geschikte bytevergelijking.

## Gevonden en hersteld

1. **Bovenaanzicht verloor de orthografische projectie na een scene-herbouw.** De eerste nieuwe componenttest reproduceerde dit bij het aanpassen van werkstukplaatsing. Het updatepad bewaart nu zowel de cameratransformatie als de camera-eigenschappen.
2. **Na tijdelijk ongeldige invoer keerde de verkeerde cameramodus terug.** Wanneer een nieuwe camera nodig is, wordt het gekozen aanzicht opnieuw toegepast. De regressietest maakt de Z-hoogte ongeldig en herstelt die daarna.
3. **Lege bekende statusvelden werden stilzwijgend overgeslagen.** Bijvoorbeeld `R:` kon daardoor als de standaardwaarde nul worden geïnterpreteerd. Bekende velden moeten nu een waarde hebben; onbekende uitbreidingsvelden blijven toegestaan. Dubbele bekende velden blijven ongeldig.
4. **Transport-opruiming aangescherpt.** Bij vrijgave van de monitor wordt de netwerk-state-handler losgekoppeld. De virtuele USB-test controleert ook vrijgave en opnieuw openen zonder expliciete disconnect.

De bestaande cancellation-test gebruikt nu een asynchrone gate in plaats van een geblokkeerde semaphore in een Task. Dit behoudt de controle dat daadwerkelijk werk stopt wanneer de Task wordt geannuleerd.

## Bugfixronde: issues #36–#93

Er stonden geen open issues. Een gerichte codereview van parsers, CAM/NC-uitvoer, controller, planner, controles en workspace leverde 32 bevestigde bugs op. Elk werd als issue geregistreerd en afzonderlijk hersteld met een eigen PR en regressietest. Alle 32 zijn gesloten.

**Machinering en NC-uitvoer**
- [#75](https://github.com/Tom-Michiels/Cupria/issues/75) Hole milling sneed de buitenste ring eerst, waardoor een los plugje vrijkwam. Padvolgorde respecteert nu: ingesloten banen vóór de omsluitende.
- [#52](https://github.com/Tom-Michiels/Cupria/issues/52) Een getransformeerde of gepaneliseerde boor-NC-laag werd een freesbaan die gaten op 2× diameter freesde. Ze wordt nu weer een boorlaag.
- [#55](https://github.com/Tom-Michiels/Cupria/issues/55) Floating-point-afronding gaf een dubbele pass op einddiepte (bv. −2,1 mm / 0,3 mm).
- [#56](https://github.com/Tom-Michiels/Cupria/issues/56) LinuxCNC: `G43 Hn` na elke `M6` voor de lengtecorrectie.
- [#54](https://github.com/Tom-Michiels/Cupria/issues/54) Houdtabs konden op afgeronde hoeken vallen; ze staan nu volledig op rechte randen.
- [#53](https://github.com/Tom-Michiels/Cupria/issues/53) Per laag paneliseren gebruikt de gedeelde bordsteek, zodat koper en contour in register blijven.
- [#86](https://github.com/Tom-Michiels/Cupria/issues/86) Concentrisch pocketen liet een bereikbare middenstrook staan. [#84](https://github.com/Tom-Michiels/Cupria/issues/84) Restbewerking gebruikte kleinere frezen niet op de restanten.
- [#76](https://github.com/Tom-Michiels/Cupria/issues/76) Tijdschatting telt nu ook de invoerbewegingen (boren was ~7× te laag).
- [#85](https://github.com/Tom-Michiels/Cupria/issues/85) De planner plande gaten dubbel na "Split drill tools".

**Import en export**
- [#36](https://github.com/Tom-Michiels/Cupria/issues/36) Excellon LZ/TZ was omgekeerd (posities 10–1000× fout). [#40](https://github.com/Tom-Michiels/Cupria/issues/40) Gereedschapsdefinities met F/S vóór C.
- [#38](https://github.com/Tom-Michiels/Cupria/issues/38) Wijzerzin Gerber-regio's, [#39](https://github.com/Tom-Michiels/Cupria/issues/39) contouren met aperture van breedte 0.
- [#37](https://github.com/Tom-Michiels/Cupria/issues/37) DXF met CRLF, [#42](https://github.com/Tom-Michiels/Cupria/issues/42) compacte SVG-puntenlijsten, [#80](https://github.com/Tom-Michiels/Cupria/issues/80) SVG-export/import-verschuiving.
- [#45](https://github.com/Tom-Michiels/Cupria/issues/45) Raster-, PDF- en QR-artwork stond ondersteboven; [#63](https://github.com/Tom-Michiels/Cupria/issues/63) kleine PDF-pagina's werden verkleind.
- G-code-import: [#77](https://github.com/Tom-Michiels/Cupria/issues/77) boorprogramma's, [#78](https://github.com/Tom-Michiels/Cupria/issues/78) volle cirkels zonder eindpunt, [#79](https://github.com/Tom-Michiels/Cupria/issues/79) onschadelijke codes (G4, G40, G49, G80, G28), [#93](https://github.com/Tom-Michiels/Cupria/issues/93) boordiameter per actief gereedschap.
- [#41](https://github.com/Tom-Michiels/Cupria/issues/41) Foutieve getallen in Gerber/Excellon/DXF gaven een crash in plaats van een foutmelding.

**Interface, controller en controles**
- [#46](https://github.com/Tom-Michiels/Cupria/issues/46) Getalvelden volgden de systeemlocale: op een Nederlandse Mac werd "−0.08" opgeslagen als −8 mm. Velden aanvaarden nu "." én "," als decimaalteken.
- [#47](https://github.com/Tom-Michiels/Cupria/issues/47) Onderste zeefdruk/soldeermasker werd als onderkoper herkend.
- [#48](https://github.com/Tom-Michiels/Cupria/issues/48) Undo per toetsaanslag bij namen, [#49](https://github.com/Tom-Michiels/Cupria/issues/49) plaatsing opslaan wiste de freesbaanoverlay, [#50](https://github.com/Tom-Michiels/Cupria/issues/50) stockvelden wisten de bedregistratie, [#87](https://github.com/Tom-Michiels/Cupria/issues/87) "Set origin" was kwadratisch in het aantal punten.
- [#51](https://github.com/Tom-Michiels/Cupria/issues/51) Het Smoothieware-antwoord `echo: echo` werd niet herkend (formaat afgeleid uit de firmwarebron, niet op een echte Carvera bevestigd).
- [#83](https://github.com/Tom-Michiels/Cupria/issues/83) De randafstandscontrole gebruikte de ruwe contour en faalde altijd bij Gerber-outlines.

Wijzigingen in SwiftUI-bindingen (#46, #48, #49, #50, #87) zijn gecompileerd en waar mogelijk via kernlogica getest, maar niet interactief bediend.

## GUI- en CNC-ronde: issues #102–#131

Op basis van [de analyse van bestaande PCB-CAM-software](PCB-CAM-ANALYSE-NL.md):
- Carvera-dialect met één programma en veilige `M6`-wissels (#104);
- keuze van uitvoermodus en stappen (#105);
- tijd per stap en een tooltijdlijn (#106);
- stappenbalk met status (#107);
- laagrollen met Gerber X2-detectie (#108);
- visuele freeskaarten (#109) en compacte jobregels (#110);
- uitleg in ⓘ-popovers (#111);
- gegroepeerde bewerkingen (#112);
- consistente namen (#113);
- één Make PCB-ingang (#114) en een herziene controller (#115);
- off-screen snapshots (#102);
- het voorbeeldbord “LED badge” (#131).

Zie de renders in de analyse.

## Geteste gebieden

De volledige suite draait opnieuw: Gerber/Excellon en interchange (inclusief G-code-boorprogramma's en SVG-roundtrip), polygonbewerkingen, isolatie, clearing/restbewerking, boorgaten en sleuven, volgorde-optimalisatie, contouren en tabs, registratie/panelen, hoogtecompensatie, gereedschapstoewijzing, stock-afhankelijke dieptes, preflight, verschillende postprocessors, projectserialisatie en integriteit van geëxporteerde jobpakketten. De Carvera Air-sensorfixture doorloopt plannen, NC-generatie, export, opnieuw openen en checksumcontrole.

Toegevoegd voor de controller: ieder mogelijk splitpunt van een statusframe; gewijzigde payload-/CRC-bytes en herstel; 100.000 deterministische ruisbytes met begrensde decoderbuffers; acht seconden time-out terwijl de peer nog ongerelateerde tekst terugstuurt; USB-vrijgave tijdens deinitialisatie. Bestaande tests controleren TCP tekst/framing, USB 115200, direct opnieuw verbinden, wisselen van protocol, verbroken sockets, inchconversie en gescheiden machine-/werkcoördinaten.

De native scenechecks voeren hetzelfde updatepad uit als de SwiftUI-wrapper: projectie bewaren/herstellen, zichtbaarheid van behuizing/spindel/freesbanen, XYZ-omzetting en herstel na ongeldige plaatsingsinvoer. Ze openen of bedienen geen desktopvenster.

## Herhalen

```sh
./scripts/check-local.sh /tmp/cupria-debug.json
swift run --package-path app -c release CopperChecks /tmp/cupria-release.json
swift run --package-path app --scratch-path /tmp/cupria-asan --sanitize address CopperChecks /tmp/cupria-asan.json
./scripts/render-machine-preview.sh /tmp/cupria-scenes
./app/build-app.sh
```

Voor nog openstaande GUI-acceptatie: ontgrendel de Mac en controleer import/save/reopen, Fabrication-stappen en export, het controllerprofiel, verbindingsfouten en disconnect, stockvelden, cameramodi na edits, zichtbaarheidstoggles en de inspectieschuif. Hardwareacceptatie vereist vervolgens een echte Carvera Air en gecontroleerde vergelijking met de communitycontroller. Deze openstaande punten zijn niet als geslaagd afgevinkt.

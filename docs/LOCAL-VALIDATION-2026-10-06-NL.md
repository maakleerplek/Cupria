# Lokale validatie van Cupria — 6 oktober 2026

## Resultaten

| Controle | Resultaat | Bewijs |
|---|---|---|
| Bestaande regressiesuite op main | 128/128 checkfuncties geslaagd | Aanleiding voor gerichte uitbreiding, geen nieuwe fout in de bestaande suite |
| Uitgebreide debug-suite | 133/133 geslaagd | [JSON](../audit/validation-2026-10-06/debug.json) |
| Geoptimaliseerde release-suite | 133/133 geslaagd | [JSON](../audit/validation-2026-10-06/release.json) |
| Afzonderlijke AddressSanitizer-build | 133/133 geslaagd; geen ASan-foutmeldingen | [JSON](../audit/validation-2026-10-06/address-sanitizer.json) |
| Native SceneKit-updatepad | 9/9 geslaagd | [JSON](../audit/validation-2026-10-06/scene.json) |
| Perspectief/boven/vooraanzicht | Gerenderd met het productie-machinemodel | `scripts/render-machine-preview.sh` |
| Native app | Debug- en releasebuild geslaagd | Swift 6 / macOS ARM64 |
| Distributiearchief | Uitgepakt, ad-hoc signature geldig, executable identiek aan de gebouwde `.app` | SHA256 hieronder |
| XCTest | Niet uitgevoerd | Alleen Command Line Tools geselecteerd; standalone runner gebruikt dezelfde testfuncties |
| Interactieve GUI | Niet uitgevoerd in deze ronde | Native bedieningstool meldt herhaaldelijk dat de Mac vergrendeld is; ontgrendeling gevraagd |
| Fysieke CNC / controllerfirmware | Niet uitgevoerd | TCP-loopback en USB-pseudo-terminal; geen machine aangesloten of bewogen |
| GitHub Actions | Uitgeschakeld | Alle builds en checks lokaal |

Eén van de 133 functies schrijft alleen referentiefixtures wanneer de optionele exportvariabele is ingesteld. De andere 132 controleren gedrag. De 9 SceneKit-checks zijn aanvullende componenttests, geen muis-/toetsenbordtest van de volledige SwiftUI-interface. AddressSanitizer heeft de uitgevoerde paden gecontroleerd; dit bewijst geen afwezigheid van alle mogelijke geheugenfouten.

Getest distributiearchief `Cupria-macOS-arm64.zip`:

```text
8e2e2803232b39822db4d5bb5358d00e37b86c600c182ef79b600d0af3f31f63
```

De executable in de ZIP is vergeleken met de ondertekende executable in `Cupria.app`. De ruwe Swift-build wijkt door de latere bundle-ondertekening af en is daarvoor geen geschikte bytevergelijking.

## Gevonden en hersteld

1. **Bovenaanzicht verloor de orthografische projectie na een scene-herbouw.** De eerste nieuwe componenttest reproduceerde dit bij het aanpassen van werkstukplaatsing. Het updatepad bewaart nu zowel de cameratransformatie als de camera-eigenschappen.
2. **Na tijdelijk ongeldige invoer keerde de verkeerde cameramodus terug.** Wanneer een nieuwe camera nodig is, wordt het gekozen aanzicht opnieuw toegepast. De regressietest maakt de Z-hoogte ongeldig en herstelt die daarna.
3. **Lege bekende statusvelden werden stilzwijgend overgeslagen.** Bijvoorbeeld `R:` kon daardoor als de standaardwaarde nul worden geïnterpreteerd. Bekende velden moeten nu een waarde hebben; onbekende uitbreidingsvelden blijven toegestaan. Dubbele bekende velden blijven ongeldig.
4. **Transport-opruiming aangescherpt.** Bij vrijgave van de monitor wordt de netwerk-state-handler losgekoppeld. De virtuele USB-test controleert ook vrijgave en opnieuw openen zonder expliciete disconnect.

De bestaande cancellation-test gebruikt nu een asynchrone gate in plaats van een geblokkeerde semaphore in een Task. Dit behoudt de controle dat daadwerkelijk werk stopt wanneer de Task wordt geannuleerd.

## Geteste gebieden

De volledige bestaande suite draait opnieuw: Gerber/Excellon en interchange, polygonbewerkingen, isolatie, clearing/restbewerking, boorgaten en sleuven, volgorde-optimalisatie, contouren en tabs, registratie/panelen, hoogtecompensatie, gereedschapstoewijzing, stock-afhankelijke dieptes, preflight, verschillende postprocessors, projectserialisatie en integriteit van geëxporteerde jobpakketten. De Carvera Air-sensorfixture doorloopt plannen, NC-generatie, export, opnieuw openen en checksumcontrole.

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

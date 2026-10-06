# Cupria: usabilityanalyse en twintig verbeteringen

6 oktober 2026 · native macOS · Carvera Air als uitgewerkt PCB-profiel

## Methode en grenzen van de conclusie

Deze analyse gebruikt de bestaande FlatCAM-audit, codecontrole van Cupria, de officiële Makera-documentatie, concrete foutscenario's en lokale regressietests. De primaire beoordelingscriteria zijn: hoe snel de gebruiker een geldige job kan maken, hoe zichtbaar de gevolgen van instellingen zijn, of fouten vóór export worden ontdekt, of resultaten reproduceerbaar zijn en of herstel werk behoudt.

Dit is een heuristische analyse, geen gebruikersonderzoek met gemeten taakduur of tevredenheidsscores. De eerder geteste 24 GUI-operaties behoren tot de baseline. De nieuwe Fabrication-schermen zijn lokaal gecompileerd, maar hun interactieve acceptatie is nog open: de native bedieningsdienst crasht bij acties. Er zijn op 6 oktober nieuwe SkyComputerUseService-crashrapporten (EXC_BREAKPOINT/SIGTRAP, Array.remove(at:)); daarmee is geen appcrash of geslaagde GUI-test aangetoond. Ook fysieke PCB-resultaten zijn niet getest.

## Gebruikers en taken

- **Eerste PCB op een Air:** importeert koper, gaten en contour, wil een passend startrecept en een begrijpelijke overdracht naar Carvera Controller.
- **Ervaren PCB-maker:** wil gereedschappen, snededieptes, overlap, tabs en bestandsrollen kunnen aanpassen zonder toewijzingen kwijt te raken.
- **Dubbelzijdige PCB:** moet expliciet één koperzijde kiezen; een planner mag beide zijden niet stilzwijgend combineren. Het fysieke omdraaien en uitlijnen blijft een afzonderlijke taak.
- **Andere CNC:** moet generieke bestanden zonder M6 kunnen gebruiken; Air-specifieke keuzes mogen die route niet overnemen.
- **Herstel na een wijziging:** een andere printdikte, verwijderd gereedschap, aangepast project of geannuleerde berekening mag geen ongemerkt verouderde export opleveren.

## Bevindingen langs de workflow

**Import en betekenis.** Een geometrische laagsoort zegt niet of een Gerber de koperzijde, soldeermasker of bordcontour bevat. De oude suggestie koos de eerste koperlaag en zocht een contour op naam. Dit kon onduidelijke keuzes of ontbrekende stappen opleveren. Expliciete, opgeslagen PCB-rollen en een verplichte keuze bij meerdere koperzijden maken de betekenis zichtbaar. Bestandsnaamherkenning blijft een voorstel, geen bewijs dat het fabricagebestand de juiste zijde bevat.

**Setup en gereedschappen.** De oude start combineerde een generieke machine met Makera-gereedschappen en een staande standaardplaat. Het nieuwe Air-recept kiest 150 × 100 mm stock, handmatige M6-wissels, controller-leveling tenzij al een kaart is geïmporteerd, 5 mm retract en 0,1 mm graveren. Stockdikte en klemvrijloop zijn meetwaarden die de gebruiker moet bevestigen. Presets vernieuwen behoudt gereedschap-ID's, nummers en eigen cutters. Gebruikte tools kunnen niet ongemerkt verwijderd worden.

**Planning en geometrie.** Gemengde boorbestanden vereisten handmatig splitsen. De nieuwe planner splitst, kiest een passende boor of frees, verwerkt slots en weigert een incompleet plan. De clearing gebruikt de echte bordcontour; contourfrezen krijgt standaard nul extra maattoeslag. Interne uitsparingen blijven vóór het losfrezen van de buitenrand. De baan- en boorvolgorde verkorten verplaatsingen zonder geometrie of gaten weg te laten.

**Feedback en herstel.** Alleen een fout bij Generate is te laat. De readiness-lijst verzamelt vindbare problemen en stuurt naar de relevante pagina. Een preview toont stock, oorsprong en afzonderlijke bewerkingen. Langlopende berekeningen kunnen worden geannuleerd; uitkomsten worden verworpen als hun invoer veranderde. Afbreken is coöperatief: een reeds lopende native polygonbewerking kan eerst moeten terugkeren.

**Export en controller.** Alleen NC exporteren verliest de context van gereedschap, plaat en nulpunt. Het nieuwe pakket bewaart die context, controleert de bronvingerafdruk en schrijft/verifieert SHA-256-controlesommen. De controller-handoff noemt de werkelijk gebruikte tools, de gekozen levelingroute en het te laden programma. Zowel het gecombineerde Air-bestand als individuele Air-stappen bevatten een passende M6-wissel. Een generiek profiel krijgt geen M6.

## Twintig gekozen verbeteringen

De volgorde combineert praktisch effect en implementatieafhankelijkheden. “Hoog” betekent dat het probleem een ongeldige job, verloren werk of een foutieve machineroute kan veroorzaken; “middel” vermindert vooral terugkerend bedieningswerk. De frequenties zijn verwachtingen uit de taakstructuur, geen gemeten gebruikersdata.

| Nr. | Probleem → geïmplementeerde verbetering | Impact / wanneer | PR | Lokale verificatie |
|---|---|---|---|---|
| 1 | Verspreide defaults → Air-PCB-startrecept met expliciete plaatsing | Hoog / eerste setup | #13 | Recipe, positie en dubbele leveling |
| 2 | Preset laden verbreekt referenties → behoud van tool-ID's en eigen cutters | Hoog / bibliotheekupdate | #14 | Idempotentie en referentiebehoud |
| 3 | Bestanden hebben onduidelijke functie → opgeslagen PCB-laagrollen | Hoog / iedere import | #15 | Contour, koperzijde, masker en round-trip |
| 4 | Handmatig splitsen en toewijzen → complete planner voor gaten/slots | Hoog / iedere PCB-job | #16 | Gemengde diameters, slots, ontbrekende tool, herplanning |
| 5 | Verborgen bewerkingsinstellingen → eigen passes/overlap/tabs, juiste contourmaat | Hoog / fijnregeling | #17 | Maatvaste contour en parametergrenzen |
| 6 | Clearing buiten het werkstuk → begrenzing door echte PCB-contour | Hoog / koperverwijdering | #18 | Swept area binnen driehoek en buiten koper |
| 7 | Buitenrand te vroeg los → interne uitsparingen eerst | Hoog / contour met gaten | #19 | Contour- en NC-volgorde |
| 8 | Slechte instappunten → begrensde zoekactie op contourvertices | Middel / veel contouren | #20 | Geen langere travel; gelijke snijlengte |
| 9 | Lange boorverplaatsingen → geoptimaliseerde gatenvolgorde | Middel / veel gaten | #21 | Kortere route, behoud duplicaten |
| 10 | Ongeldige/lokale CSV → gevalideerde immutable hoogtekaart en komma-invoer | Hoog / offline leveling | #22 | Ongeldige decode, interpolatie, CSV |
| 11 | Zeer grote jobs laten de app doorwerken → NC-limiet en annuleringspunten | Hoog / complexe invoer | #23 | Vroege afwijzing van excessief peck-boren en annulering van een worker |
| 12 | Fouten pas na Generate → aanklikbare job-readinesslijst | Hoog / iedere job | #24 | Meerdere fouten met herstelpagina |
| 13 | Plaatsing en banen niet samen zichtbaar → stock-/baanpreview | Hoog / controle voor export | #25 | Native build; GUI-acceptatie open |
| 14 | Grote sheet en onduidelijke bediening → compactere indeling en shortcuts | Middel / laptop en toetsenbord | #26 | Native build; visueel/VoiceOver open |
| 15 | Verkeerde cutterkeuze → bewerkingsgerichte toolkeuze en toewijzingsbescherming | Hoog / stap bewerken | #27 | Build plus bestaande cutterregressies |
| 16 | Verouderde async-uitkomst → annuleren en bron-/taakcontrole | Hoog / wijziging tijdens berekening | #28 | Build/codecontrole; interactietest open |
| 17 | Printdikte wijzigt maar einddiepte niet → gekoppelde doorloopdiepte | Hoog / plaatwissel | #29 | Diktewijziging en ongeldig doorloopbedrag |
| 18 | Oncontroleerbare of oude export → broncontrole en manifest | Hoog / ieder exportpakket | #30 | Round-trip, gewijzigde bron en bestanddetectie |
| 19 | Onduidelijke overdracht → controllerstappen op basis van echte job/tools | Hoog / iedere machine-overdracht | #31 | Air/losse bestanden en beide levelingroutes |
| 20 | Onjuiste footprint → correct snijbereik voor stock/probing | Hoog / randgevallen en leveling | #32 | Geen dubbel getelde boorradius; grensoverschrijding |

PR #33 voegt de geïntegreerde sensorbordtest, dit verslag, kleine integratiecorrecties en de voorbeeldexport toe. De eerste twaalf PR's blijven de basis van deze reeks. Onafhankelijke wijzigingen hebben een eigen PR; latere PR's bouwen op eerdere voort.

## Praktische acceptatiescenario's

| Scenario | Verwacht resultaat | Bewijs |
|---|---|---|
| Meegeleverd sensorbord → Air-recept → plan → export | Isolatie, clearing, 14 gaten, buitencontour; M6 T2/T3; compleet pakket | `testAirSensorFixtureEndToEnd` |
| Meerdere diameters plus slot | Alle geometrie toegewezen of concrete melding over ontbrekende tool | `testPCBPlannerAssignsMixedHolesAndSlotsWithoutDuplicates` |
| Stock 1,6 → 2,4 mm | Gekoppelde doorloopdiepte volgt mee; handmatige diepte blijft bewust handmatig | `testThroughDepthTracksStockWithoutChangingEngravingDepth` |
| Presets opnieuw laden | Geen kapotte jobreferenties; custom tool behouden | `testRefreshingPresetsPreservesJobsAndCustomTools` |
| Hoogtekaart plus controller-leveling | Job wordt geweigerd | Bestaande dubbele-levelingregressie en preflight |
| Export na projectwijziging / gewijzigd NC-bestand | Oude bron geweigerd / manifestcontrole faalt | `testExportDetectsStaleInputsAndChangedFiles` |
| Air per ongeluk als ATC configureren | Profiel weigert automatische wisselmodus | `testAirCannotAccidentallyBecomeAnATCProfile` |
| Algemeen GRBL-profiel | Afzonderlijke NC-bestanden zonder M6 | Gecombineerde jobregressies |

De definitieve lokale suite telt 114 geslaagde functies (113 gedragstests en één optionele reference-exportfunctie). De standalone runner gebruikt dezelfde testfuncties als XCTest; op deze host ontbreekt full Xcode en is XCTest zelf niet uitgevoerd. Alle PR-checkpoints en builds zijn lokaal uitgevoerd; GitHub Actions blijft uit.

## Wat nog niet bewezen is

Nieuwe GUI-bediening, visuele afwerking bij alle schermgroottes, VoiceOver, daadwerkelijke Carvera Controller-import, probe-/toolcalibratie en gefreesde PCB-kwaliteit moeten nog worden gecontroleerd. Er is geen claim van fysieke “plug-and-play”-certificering, van volledige FlatCAM-pariteit of van meetbaar betere usability bij echte operators. UV-masker- en laserproductie zijn geen automatisch onderdeel van de planner. Directe USB/netwerkbesturing en machine-start blijven buiten deze versie.

## Bronnen

- [Makera speeds & feeds](https://wiki.makera.com/en/speeds-and-feeds), opnieuw uitgelezen op 6 oktober 2026: gereedschapspecifieke PCB-startwaarden.
- [Air LED PCB-handleiding](https://wiki.makera.com/en/Air/Manual/Air-LED-Light): voorbeeldtools, controller-leveling en begeleide toolwissels.
- [Makera supported codes](https://wiki.makera.com/en/supported-codes): M6 en ondersteunde controlleropdrachten.
- [Air controllerhandleiding](https://wiki.makera.com/en/Air/Manual/Air-software): overdracht en taakinstellingen.
- De bestaande [FlatCAM-audit](../audit/Verslag.html) en [eerste workflowanalyse](WORKFLOW-REVIEW.md).

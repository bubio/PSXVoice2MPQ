// ignore: unused_import
import 'package:intl/intl.dart' as intl;

import 'app_localizations.dart';

// ignore_for_file: type=lint

/// The translations for German (`de`).
class AppLocalizationsDe extends AppLocalizations {
  AppLocalizationsDe([String locale = 'de']) : super(locale);

  @override
  String get appTitle => 'PSXVoice2MPQ';

  @override
  String get inputFolder => 'Eingabeordner';

  @override
  String get outputFolder => 'Ausgabeordner';

  @override
  String get selectInputFolder => 'ps1_assets-Ordner auswählen';

  @override
  String get selectOutputFolder => 'Ausgabeordner für MPQ-Dateien auswählen';

  @override
  String get buildMpq => 'MPQ erstellen';

  @override
  String get browse => 'Durchsuchen';

  @override
  String get notSelected => 'Nicht ausgewählt';

  @override
  String get inputFolderHint =>
      'Ordner mit STREAM*.DIR/BIN-Dateien von PS1-Disc';

  @override
  String get outputFolderHint => 'Zielordner für generierte MPQ-Dateien';

  @override
  String get clickBuildToStart => 'Klicken Sie auf Erstellen, um zu beginnen';

  @override
  String get starting => 'Wird gestartet...';

  @override
  String processing(String fileName) {
    return 'Verarbeitung: $fileName';
  }

  @override
  String filesProgress(int processed, int total) {
    return '$processed / $total Dateien';
  }

  @override
  String get initializing => 'Initialisierung...';

  @override
  String get extractingBinaries => 'Binärdateien werden extrahiert...';

  @override
  String get findingStreamFiles => 'Stream-Dateien werden gesucht...';

  @override
  String extractingStream(String streamName) {
    return '$streamName wird extrahiert...';
  }

  @override
  String convertingVagFiles(String streamName) {
    return 'VAG-Dateien von $streamName werden konvertiert...';
  }

  @override
  String creatingMpq(String streamName) {
    return 'MPQ für $streamName wird erstellt...';
  }

  @override
  String get cleaningUp => 'Aufräumen...';

  @override
  String get complete => 'Fertig!';

  @override
  String get buildFailed => 'Build fehlgeschlagen';

  @override
  String get errorSmpqNotFound => 'smpq-Befehl nicht gefunden.';

  @override
  String get errorNoStreamFiles =>
      'Keine STREAM*.DIR-Dateien im ausgewählten Ordner gefunden.';

  @override
  String get errorOutputDirectoryNotFound =>
      'Ausgabeverzeichnis existiert nicht.';

  @override
  String get errorFilePicker => 'Der Dateidialog konnte nicht geöffnet werden.';

  @override
  String convertingToMp3(String streamName) {
    return 'Konvertiere WAV zu MP3 von $streamName...';
  }

  @override
  String enhancingAudio(String streamName) {
    return 'Stimmen in $streamName werden verbessert...';
  }

  @override
  String get settings => 'Einstellungen';

  @override
  String get language => 'Sprache';

  @override
  String get clearCache => 'Cache löschen';

  @override
  String get cacheCleared => 'Cache gelöscht';

  @override
  String get cacheClearFailed => 'Der Cache konnte nicht gelöscht werden';

  @override
  String get version => 'Version';

  @override
  String get licenses => 'Open-Source-Lizenzen';

  @override
  String get licensesSection => 'Lizenzen';

  @override
  String get superResolutionSection => 'Sprachverbesserung';

  @override
  String get enableSuperResolution => 'Sprachqualität verbessern';

  @override
  String get superResolutionNote =>
      'Wandelt die 11-kHz-Sprachaufnahmen in 44,1 kHz um. Das dauert eine Weile (auf einem schnellen PC etwa die Hälfte der Audiolänge, rund eine Stunde pro Sprache).';

  @override
  String superResolutionModelDownloadNote(String model, String size) {
    return 'Das $model-Modell ($size) wird zu Beginn des ersten Builds heruntergeladen.';
  }

  @override
  String get superResolutionEngine => 'Modell';

  @override
  String get settingsSpeedPriority => 'Schnellere Verarbeitung';

  @override
  String get settingsQualityPriority => 'Feinere Klangdetails';

  @override
  String get settingsProcessingLoad => 'Rechenaufwand';

  @override
  String get settingsLocalModel => 'Lokales Modell';

  @override
  String get settingsVoiceFixerLoad => 'Geringer';

  @override
  String get settingsFlashSrLoad => 'Höher';

  @override
  String get settingsBackendCpu => 'Verarbeitung auf der CPU';

  @override
  String get settingsBackendMlx => 'GPU-Verarbeitung mit MLX';

  @override
  String get settingsBackendColab => 'Cloud-GPU im Browser';

  @override
  String get settingsBackendGpuRequired =>
      'FlashSR benötigt eine unterstützte GPU';

  @override
  String get settingsBackendAccountRequired =>
      'Ein Google-Konto ist erforderlich';

  @override
  String get downloadedModels => 'Heruntergeladene Modelle';

  @override
  String deleteModel(String model) {
    return '$model löschen';
  }

  @override
  String get noDownloadedModels => 'Keine Modelle heruntergeladen.';

  @override
  String get deleteModelDescription =>
      'Zwischengespeicherte Audiodateien bleiben erhalten. Bei der nächsten lokalen Verwendung wird das Modell erneut heruntergeladen.';

  @override
  String modelDeleted(String model) {
    return '$model gelöscht';
  }

  @override
  String modelDeleteFailed(String model) {
    return '$model konnte nicht gelöscht werden';
  }

  @override
  String get settingsStorage => 'Cache';

  @override
  String get settingsCacheDescription =>
      'Verbessertes Audio und temporäre Build-Dateien löschen.';

  @override
  String get settingsApp => 'App';

  @override
  String get settingsFirstBuildDownload =>
      'Das Modell wird beim ersten Erstellen automatisch heruntergeladen.';

  @override
  String get flashSrNote =>
      'Wandelt die 11-kHz-Sprachaufnahmen auf der GPU eines Mac mit Apple Silicon (macOS 14 oder neuer) in 44,1 kHz um. Das dauert eine Weile (rund 2,5 Stunden pro Sprache).';

  @override
  String get flashSrLocalUnsupported =>
      'FlashSR läuft in der App nur auf einem Mac mit Apple Silicon (macOS 14 oder neuer). Verwenden Sie auf diesem Computer Google Colab.';

  @override
  String downloadingModel(String model) {
    return '$model-Modell wird heruntergeladen...';
  }

  @override
  String get modelDownloadFailed => 'Download des Modells fehlgeschlagen';

  @override
  String get buildCancelled => 'Abgebrochen';

  @override
  String get modelDownloadCancelTitle => 'Download des Modells abbrechen?';

  @override
  String get modelDownloadCancelMessage =>
      'Sie können ohne Verbesserung weiter erstellen oder den Build abbrechen. Der bereits geladene Teil bleibt erhalten, und der nächste Build setzt dort fort.';

  @override
  String get continueModelDownload => 'Weiter herunterladen';

  @override
  String get stopBuild => 'Build abbrechen';

  @override
  String get buildWithoutSuperResolution => 'Ohne Verbesserung fortfahren';

  @override
  String get superResolutionBackend => 'Ausführen auf';

  @override
  String get backendLocal => 'Diesem PC';

  @override
  String get superResolutionColabNote =>
      'Läuft auf einer kostenlosen Google-Colab-GPU. Drücken Sie im Hauptfenster „Mit Colab verbessern und erstellen“ und folgen Sie den Schritten.';

  @override
  String colabImportDone(int count) {
    return '$count verbesserte Stimmen importiert.';
  }

  @override
  String colabImportFailed(String error) {
    return 'Import fehlgeschlagen: $error';
  }

  @override
  String get openFolder => 'Ordner öffnen';

  @override
  String get colabStep2Title => 'In Colab umwandeln';

  @override
  String get openColab => 'Colab öffnen';

  @override
  String get colabStep3Title => 'Ergebnis importieren und erstellen';

  @override
  String colabStep3Found(String path) {
    return 'Gefunden: $path';
  }

  @override
  String colabStep3Imported(int done, int total) {
    return '$done von $total Stimmen importiert';
  }

  @override
  String get importAndBuild => 'Importieren und erstellen';

  @override
  String get chooseFile => 'Datei wählen…';

  @override
  String get chooseOtherFile => 'Andere Datei wählen';

  @override
  String get colabStart => 'Mit Colab verbessern und erstellen…';

  @override
  String get colabWizardTitle => 'Mit Google Colab verbessern';

  @override
  String colabStepOf(int step) {
    return 'Schritt $step von 2';
  }

  @override
  String get colabStep2Open => 'Drücken Sie unten „Colab öffnen“.';

  @override
  String get colabStep2Run =>
      'Wählen Sie in Colab „Laufzeit → Alle ausführen“.';

  @override
  String get colabStep2Upload =>
      'Unter der ersten Zelle (Input) erscheint eine kleine Schaltfläche „Dateien auswählen“. Klicken Sie darauf und wählen Sie sr_input.zip im Ausgabeordner.';

  @override
  String get colabStep2Wait =>
      'Am Ende wird sr_output.zip heruntergeladen. Lassen Sie den Colab-Tab bis dahin offen.';

  @override
  String get colabStep2Arrived =>
      'sr_output.zip wurde heruntergeladen. Drücken Sie „Weiter“.';

  @override
  String get colabStep3Explain =>
      'Importiert die verbesserten Stimmen aus sr_output.zip und erstellt die MPQ-Dateien.';

  @override
  String get colabStep3NotFound =>
      'sr_output.zip wurde im Download-Ordner nicht gefunden. Wählen Sie die Datei selbst.';

  @override
  String get wizardBack => 'Zurück';

  @override
  String get wizardNext => 'Weiter';
}

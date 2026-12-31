// ignore: unused_import
import 'package:intl/intl.dart' as intl;

import 'app_localizations.dart';

// ignore_for_file: type=lint

/// The translations for English (`en`).
class AppLocalizationsEn extends AppLocalizations {
  AppLocalizationsEn([String locale = 'en']) : super(locale);

  @override
  String get appTitle => 'PSXVoice2MPQ';

  @override
  String get inputFolder => 'Input Folder';

  @override
  String get outputFolder => 'Output Folder';

  @override
  String get selectInputFolder => 'Select ps1_assets folder';

  @override
  String get selectOutputFolder => 'Select output folder for MPQ files';

  @override
  String get buildMpq => 'Build MPQ';

  @override
  String get browse => 'Browse';

  @override
  String get notSelected => 'Not selected';

  @override
  String get inputFolderHint =>
      'Folder containing STREAM*.DIR/BIN files from PS1 disc';

  @override
  String get outputFolderHint => 'Destination folder for generated MPQ files';

  @override
  String get clickBuildToStart => 'Click Build to start';

  @override
  String get starting => 'Starting...';

  @override
  String processing(String fileName) {
    return 'Processing: $fileName';
  }

  @override
  String filesProgress(int processed, int total) {
    return '$processed / $total files';
  }

  @override
  String get initializing => 'Initializing...';

  @override
  String get extractingBinaries => 'Extracting binaries...';

  @override
  String get findingStreamFiles => 'Finding stream files...';

  @override
  String extractingStream(String streamName) {
    return 'Extracting $streamName...';
  }

  @override
  String convertingVagFiles(String streamName) {
    return 'Converting VAG files from $streamName...';
  }

  @override
  String creatingMpq(String streamName) {
    return 'Creating MPQ for $streamName...';
  }

  @override
  String get cleaningUp => 'Cleaning up...';

  @override
  String get complete => 'Complete!';

  @override
  String get buildFailed => 'Build Failed';

  @override
  String get errorSmpqNotFound => 'smpq command not found.';

  @override
  String get errorNoStreamFiles =>
      'No STREAM*.DIR files found in the selected folder.';

  @override
  String get errorOutputDirectoryNotFound => 'Output directory does not exist.';

  @override
  String get errorFilePicker => 'Could not open the file dialog.';

  @override
  String convertingToMp3(String streamName) {
    return 'Converting WAV to MP3 from $streamName...';
  }

  @override
  String enhancingAudio(String streamName) {
    return 'Enhancing voices in $streamName...';
  }

  @override
  String get settings => 'Settings';

  @override
  String get language => 'Language';

  @override
  String get clearCache => 'Clear Cache';

  @override
  String get cacheCleared => 'Cache cleared';

  @override
  String get cacheClearFailed => 'Could not clear the cache';

  @override
  String get version => 'Version';

  @override
  String get licenses => 'Open Source Licenses';

  @override
  String get licensesSection => 'Licenses';

  @override
  String get superResolutionSection => 'Voice enhancement';

  @override
  String get enableSuperResolution => 'Enhance voice quality';

  @override
  String get superResolutionNote =>
      'Converts the 11 kHz voices to 44.1 kHz. This takes a while (about half the audio length on a fast PC; about an hour per language).';

  @override
  String superResolutionModelDownloadNote(String model, String size) {
    return 'The $model model ($size) is downloaded at the start of the first build.';
  }

  @override
  String get superResolutionEngine => 'Model';

  @override
  String get settingsSpeedPriority => 'Faster processing';

  @override
  String get settingsQualityPriority => 'Finer audio detail';

  @override
  String get settingsProcessingLoad => 'Processing load';

  @override
  String get settingsLocalModel => 'Local model';

  @override
  String get settingsVoiceFixerLoad => 'Lighter';

  @override
  String get settingsFlashSrLoad => 'Heavier';

  @override
  String get settingsBackendCpu => 'Runs on the CPU';

  @override
  String get settingsBackendMlx => 'Runs on the GPU with MLX';

  @override
  String get settingsBackendColab => 'Cloud GPU in the browser';

  @override
  String get settingsBackendGpuRequired => 'FlashSR needs a supported GPU';

  @override
  String get settingsBackendAccountRequired => 'A Google Account is required';

  @override
  String get downloadedModels => 'Downloaded models';

  @override
  String deleteModel(String model) {
    return 'Delete $model';
  }

  @override
  String get noDownloadedModels => 'No models downloaded.';

  @override
  String get deleteModelDescription =>
      'Cached audio will be kept. The next local build using this model will download it again.';

  @override
  String modelDeleted(String model) {
    return 'Deleted $model';
  }

  @override
  String modelDeleteFailed(String model) {
    return 'Could not delete $model';
  }

  @override
  String get settingsStorage => 'Cache';

  @override
  String get settingsCacheDescription =>
      'Clear enhanced audio and temporary build files.';

  @override
  String get settingsApp => 'App';

  @override
  String get settingsFirstBuildDownload =>
      'The model downloads automatically on the first build.';

  @override
  String get flashSrNote =>
      'Converts the 11 kHz voices to 44.1 kHz on the GPU of a Mac with Apple Silicon (macOS 14 or later). This takes a while (about 2.5 hours per language).';

  @override
  String get flashSrLocalUnsupported =>
      'FlashSR runs in the app only on a Mac with Apple Silicon (macOS 14 or later). On this computer, use Google Colab.';

  @override
  String downloadingModel(String model) {
    return 'Downloading the $model model...';
  }

  @override
  String get modelDownloadFailed => 'Model download failed';

  @override
  String get buildCancelled => 'Cancelled';

  @override
  String get modelDownloadCancelTitle => 'Stop the model download?';

  @override
  String get modelDownloadCancelMessage =>
      'You can build without super-resolution, or stop the build. The downloaded part is kept, and the next build continues from there.';

  @override
  String get continueModelDownload => 'Keep downloading';

  @override
  String get stopBuild => 'Stop the build';

  @override
  String get buildWithoutSuperResolution => 'Build without super-resolution';

  @override
  String get superResolutionBackend => 'Run on';

  @override
  String get backendLocal => 'This PC';

  @override
  String get superResolutionColabNote =>
      'Runs on a free Google Colab GPU. Press \"Enhance on Colab and build\" on the main screen and follow the steps.';

  @override
  String colabImportDone(int count) {
    return 'Imported $count enhanced voices.';
  }

  @override
  String colabImportFailed(String error) {
    return 'Import failed: $error';
  }

  @override
  String get openFolder => 'Open folder';

  @override
  String get colabStep2Title => 'Convert on Colab';

  @override
  String get openColab => 'Open Colab';

  @override
  String get colabStep3Title => 'Import the result and build';

  @override
  String colabStep3Found(String path) {
    return 'Found: $path';
  }

  @override
  String colabStep3Imported(int done, int total) {
    return '$done of $total voices imported';
  }

  @override
  String get importAndBuild => 'Import and build';

  @override
  String get chooseFile => 'Choose file…';

  @override
  String get chooseOtherFile => 'Choose another file';

  @override
  String get colabStart => 'Enhance on Colab and build…';

  @override
  String get colabWizardTitle => 'Enhance on Google Colab';

  @override
  String colabStepOf(int step) {
    return 'Step $step of 2';
  }

  @override
  String get colabStep2Open => 'Press \"Open Colab\" below.';

  @override
  String get colabStep2Run => 'In Colab, choose Runtime → Run all.';

  @override
  String get colabStep2Upload =>
      'A small \"Choose Files\" button appears under the first cell (Input). Click it and choose sr_input.zip in the output folder.';

  @override
  String get colabStep2Wait =>
      'When it finishes, sr_output.zip is downloaded. Keep the Colab tab open until then.';

  @override
  String get colabStep2Arrived =>
      'sr_output.zip has been downloaded. Press Next.';

  @override
  String get colabStep3Explain =>
      'Imports the enhanced voices from sr_output.zip and builds the MPQ files.';

  @override
  String get colabStep3NotFound =>
      'sr_output.zip was not found in the Downloads folder. Choose it yourself.';

  @override
  String get wizardBack => 'Back';

  @override
  String get wizardNext => 'Next';
}

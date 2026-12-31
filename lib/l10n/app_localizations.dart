import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:intl/intl.dart' as intl;

import 'app_localizations_de.dart';
import 'app_localizations_en.dart';
import 'app_localizations_fr.dart';
import 'app_localizations_ja.dart';
import 'app_localizations_sv.dart';

// ignore_for_file: type=lint

/// Callers can lookup localized strings with an instance of AppLocalizations
/// returned by `AppLocalizations.of(context)`.
///
/// Applications need to include `AppLocalizations.delegate()` in their app's
/// `localizationDelegates` list, and the locales they support in the app's
/// `supportedLocales` list. For example:
///
/// ```dart
/// import 'l10n/app_localizations.dart';
///
/// return MaterialApp(
///   localizationsDelegates: AppLocalizations.localizationsDelegates,
///   supportedLocales: AppLocalizations.supportedLocales,
///   home: MyApplicationHome(),
/// );
/// ```
///
/// ## Update pubspec.yaml
///
/// Please make sure to update your pubspec.yaml to include the following
/// packages:
///
/// ```yaml
/// dependencies:
///   # Internationalization support.
///   flutter_localizations:
///     sdk: flutter
///   intl: any # Use the pinned version from flutter_localizations
///
///   # Rest of dependencies
/// ```
///
/// ## iOS Applications
///
/// iOS applications define key application metadata, including supported
/// locales, in an Info.plist file that is built into the application bundle.
/// To configure the locales supported by your app, you’ll need to edit this
/// file.
///
/// First, open your project’s ios/Runner.xcworkspace Xcode workspace file.
/// Then, in the Project Navigator, open the Info.plist file under the Runner
/// project’s Runner folder.
///
/// Next, select the Information Property List item, select Add Item from the
/// Editor menu, then select Localizations from the pop-up menu.
///
/// Select and expand the newly-created Localizations item then, for each
/// locale your application supports, add a new item and select the locale
/// you wish to add from the pop-up menu in the Value field. This list should
/// be consistent with the languages listed in the AppLocalizations.supportedLocales
/// property.
abstract class AppLocalizations {
  AppLocalizations(String locale)
    : localeName = intl.Intl.canonicalizedLocale(locale.toString());

  final String localeName;

  static AppLocalizations? of(BuildContext context) {
    return Localizations.of<AppLocalizations>(context, AppLocalizations);
  }

  static const LocalizationsDelegate<AppLocalizations> delegate =
      _AppLocalizationsDelegate();

  /// A list of this localizations delegate along with the default localizations
  /// delegates.
  ///
  /// Returns a list of localizations delegates containing this delegate along with
  /// GlobalMaterialLocalizations.delegate, GlobalCupertinoLocalizations.delegate,
  /// and GlobalWidgetsLocalizations.delegate.
  ///
  /// Additional delegates can be added by appending to this list in
  /// MaterialApp. This list does not have to be used at all if a custom list
  /// of delegates is preferred or required.
  static const List<LocalizationsDelegate<dynamic>> localizationsDelegates =
      <LocalizationsDelegate<dynamic>>[
        delegate,
        GlobalMaterialLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
      ];

  /// A list of this localizations delegate's supported locales.
  static const List<Locale> supportedLocales = <Locale>[
    Locale('de'),
    Locale('en'),
    Locale('fr'),
    Locale('ja'),
    Locale('sv'),
  ];

  /// The title of the application
  ///
  /// In en, this message translates to:
  /// **'PSXVoice2MPQ'**
  String get appTitle;

  /// Label for input folder selection
  ///
  /// In en, this message translates to:
  /// **'Input Folder'**
  String get inputFolder;

  /// Label for output folder selection
  ///
  /// In en, this message translates to:
  /// **'Output Folder'**
  String get outputFolder;

  /// Dialog title for selecting input folder
  ///
  /// In en, this message translates to:
  /// **'Select ps1_assets folder'**
  String get selectInputFolder;

  /// Dialog title for selecting output folder
  ///
  /// In en, this message translates to:
  /// **'Select output folder for MPQ files'**
  String get selectOutputFolder;

  /// Build button label
  ///
  /// In en, this message translates to:
  /// **'Build MPQ'**
  String get buildMpq;

  /// Browse button label
  ///
  /// In en, this message translates to:
  /// **'Browse'**
  String get browse;

  /// Placeholder when no folder is selected
  ///
  /// In en, this message translates to:
  /// **'Not selected'**
  String get notSelected;

  /// Hint text for input folder
  ///
  /// In en, this message translates to:
  /// **'Folder containing STREAM*.DIR/BIN files from PS1 disc'**
  String get inputFolderHint;

  /// Hint text for output folder
  ///
  /// In en, this message translates to:
  /// **'Destination folder for generated MPQ files'**
  String get outputFolderHint;

  /// Initial help message
  ///
  /// In en, this message translates to:
  /// **'Click Build to start'**
  String get clickBuildToStart;

  /// Initial build step
  ///
  /// In en, this message translates to:
  /// **'Starting...'**
  String get starting;

  /// Processing file message
  ///
  /// In en, this message translates to:
  /// **'Processing: {fileName}'**
  String processing(String fileName);

  /// File progress counter
  ///
  /// In en, this message translates to:
  /// **'{processed} / {total} files'**
  String filesProgress(int processed, int total);

  /// Initialization step
  ///
  /// In en, this message translates to:
  /// **'Initializing...'**
  String get initializing;

  /// Binary extraction step
  ///
  /// In en, this message translates to:
  /// **'Extracting binaries...'**
  String get extractingBinaries;

  /// Finding stream files step
  ///
  /// In en, this message translates to:
  /// **'Finding stream files...'**
  String get findingStreamFiles;

  /// Extracting stream step
  ///
  /// In en, this message translates to:
  /// **'Extracting {streamName}...'**
  String extractingStream(String streamName);

  /// Converting VAG files step
  ///
  /// In en, this message translates to:
  /// **'Converting VAG files from {streamName}...'**
  String convertingVagFiles(String streamName);

  /// Creating MPQ step
  ///
  /// In en, this message translates to:
  /// **'Creating MPQ for {streamName}...'**
  String creatingMpq(String streamName);

  /// Cleanup step
  ///
  /// In en, this message translates to:
  /// **'Cleaning up...'**
  String get cleaningUp;

  /// Completion message
  ///
  /// In en, this message translates to:
  /// **'Complete!'**
  String get complete;

  /// Message shown when build fails
  ///
  /// In en, this message translates to:
  /// **'Build Failed'**
  String get buildFailed;

  /// Error when smpq is not found
  ///
  /// In en, this message translates to:
  /// **'smpq command not found.'**
  String get errorSmpqNotFound;

  /// Error when no stream files are found
  ///
  /// In en, this message translates to:
  /// **'No STREAM*.DIR files found in the selected folder.'**
  String get errorNoStreamFiles;

  /// Error when output directory is not found
  ///
  /// In en, this message translates to:
  /// **'Output directory does not exist.'**
  String get errorOutputDirectoryNotFound;

  /// Error title when the native file or folder picker fails to open
  ///
  /// In en, this message translates to:
  /// **'Could not open the file dialog.'**
  String get errorFilePicker;

  /// Converting WAV to MP3 step
  ///
  /// In en, this message translates to:
  /// **'Converting WAV to MP3 from {streamName}...'**
  String convertingToMp3(String streamName);

  /// Super-resolution step
  ///
  /// In en, this message translates to:
  /// **'Enhancing voices in {streamName}...'**
  String enhancingAudio(String streamName);

  /// Settings dialog title
  ///
  /// In en, this message translates to:
  /// **'Settings'**
  String get settings;

  /// Language section label in settings
  ///
  /// In en, this message translates to:
  /// **'Language'**
  String get language;

  /// Button to clear intermediate/cache files
  ///
  /// In en, this message translates to:
  /// **'Clear Cache'**
  String get clearCache;

  /// Message shown after cache is cleared
  ///
  /// In en, this message translates to:
  /// **'Cache cleared'**
  String get cacheCleared;

  /// Message shown when clearing the cache fails
  ///
  /// In en, this message translates to:
  /// **'Could not clear the cache'**
  String get cacheClearFailed;

  /// Version label in settings
  ///
  /// In en, this message translates to:
  /// **'Version'**
  String get version;

  /// Button to show open source licenses
  ///
  /// In en, this message translates to:
  /// **'Open Source Licenses'**
  String get licenses;

  /// Section title for licenses in settings
  ///
  /// In en, this message translates to:
  /// **'Licenses'**
  String get licensesSection;

  /// Settings section title for super-resolution
  ///
  /// In en, this message translates to:
  /// **'Voice enhancement'**
  String get superResolutionSection;

  /// Checkbox label for enabling super-resolution
  ///
  /// In en, this message translates to:
  /// **'Enhance voice quality'**
  String get enableSuperResolution;

  /// Note about what super-resolution does and how long it takes
  ///
  /// In en, this message translates to:
  /// **'Converts the 11 kHz voices to 44.1 kHz. This takes a while (about half the audio length on a fast PC; about an hour per language).'**
  String get superResolutionNote;

  /// Settings note while the super-resolution model is not downloaded yet
  ///
  /// In en, this message translates to:
  /// **'The {model} model ({size}) is downloaded at the start of the first build.'**
  String superResolutionModelDownloadNote(String model, String size);

  /// Label before the choice of super-resolution model
  ///
  /// In en, this message translates to:
  /// **'Model'**
  String get superResolutionEngine;

  /// No description provided for @settingsSpeedPriority.
  ///
  /// In en, this message translates to:
  /// **'Faster processing'**
  String get settingsSpeedPriority;

  /// No description provided for @settingsQualityPriority.
  ///
  /// In en, this message translates to:
  /// **'Finer audio detail'**
  String get settingsQualityPriority;

  /// No description provided for @settingsProcessingLoad.
  ///
  /// In en, this message translates to:
  /// **'Processing load'**
  String get settingsProcessingLoad;

  /// No description provided for @settingsLocalModel.
  ///
  /// In en, this message translates to:
  /// **'Local model'**
  String get settingsLocalModel;

  /// No description provided for @settingsVoiceFixerLoad.
  ///
  /// In en, this message translates to:
  /// **'Lighter'**
  String get settingsVoiceFixerLoad;

  /// No description provided for @settingsFlashSrLoad.
  ///
  /// In en, this message translates to:
  /// **'Heavier'**
  String get settingsFlashSrLoad;

  /// No description provided for @settingsBackendCpu.
  ///
  /// In en, this message translates to:
  /// **'Runs on the CPU'**
  String get settingsBackendCpu;

  /// No description provided for @settingsBackendMlx.
  ///
  /// In en, this message translates to:
  /// **'Runs on the GPU with MLX'**
  String get settingsBackendMlx;

  /// No description provided for @settingsBackendColab.
  ///
  /// In en, this message translates to:
  /// **'Cloud GPU in the browser'**
  String get settingsBackendColab;

  /// No description provided for @settingsBackendGpuRequired.
  ///
  /// In en, this message translates to:
  /// **'FlashSR needs a supported GPU'**
  String get settingsBackendGpuRequired;

  /// No description provided for @settingsBackendAccountRequired.
  ///
  /// In en, this message translates to:
  /// **'A Google Account is required'**
  String get settingsBackendAccountRequired;

  /// No description provided for @downloadedModels.
  ///
  /// In en, this message translates to:
  /// **'Downloaded models'**
  String get downloadedModels;

  /// No description provided for @deleteModel.
  ///
  /// In en, this message translates to:
  /// **'Delete {model}'**
  String deleteModel(String model);

  /// No description provided for @noDownloadedModels.
  ///
  /// In en, this message translates to:
  /// **'No models downloaded.'**
  String get noDownloadedModels;

  /// No description provided for @deleteModelDescription.
  ///
  /// In en, this message translates to:
  /// **'Cached audio will be kept. The next local build using this model will download it again.'**
  String get deleteModelDescription;

  /// No description provided for @modelDeleted.
  ///
  /// In en, this message translates to:
  /// **'Deleted {model}'**
  String modelDeleted(String model);

  /// No description provided for @modelDeleteFailed.
  ///
  /// In en, this message translates to:
  /// **'Could not delete {model}'**
  String modelDeleteFailed(String model);

  /// No description provided for @settingsStorage.
  ///
  /// In en, this message translates to:
  /// **'Cache'**
  String get settingsStorage;

  /// No description provided for @settingsCacheDescription.
  ///
  /// In en, this message translates to:
  /// **'Clear enhanced audio and temporary build files.'**
  String get settingsCacheDescription;

  /// No description provided for @settingsApp.
  ///
  /// In en, this message translates to:
  /// **'App'**
  String get settingsApp;

  /// No description provided for @settingsFirstBuildDownload.
  ///
  /// In en, this message translates to:
  /// **'The model downloads automatically on the first build.'**
  String get settingsFirstBuildDownload;

  /// Note about FlashSR in the app: where it runs and how long it takes
  ///
  /// In en, this message translates to:
  /// **'Converts the 11 kHz voices to 44.1 kHz on the GPU of a Mac with Apple Silicon (macOS 14 or later). This takes a while (about 2.5 hours per language).'**
  String get flashSrNote;

  /// Shown when FlashSR cannot run in the app on this computer
  ///
  /// In en, this message translates to:
  /// **'FlashSR runs in the app only on a Mac with Apple Silicon (macOS 14 or later). On this computer, use Google Colab.'**
  String get flashSrLocalUnsupported;

  /// Build step while the model downloads
  ///
  /// In en, this message translates to:
  /// **'Downloading the {model} model...'**
  String downloadingModel(String model);

  /// Title of the alert shown when the model download fails
  ///
  /// In en, this message translates to:
  /// **'Model download failed'**
  String get modelDownloadFailed;

  /// Build step after the user cancelled the build
  ///
  /// In en, this message translates to:
  /// **'Cancelled'**
  String get buildCancelled;

  /// Title of the dialog shown when cancel is pressed during the model download
  ///
  /// In en, this message translates to:
  /// **'Stop the model download?'**
  String get modelDownloadCancelTitle;

  /// Body of the model download cancel dialog
  ///
  /// In en, this message translates to:
  /// **'You can build without super-resolution, or stop the build. The downloaded part is kept, and the next build continues from there.'**
  String get modelDownloadCancelMessage;

  /// Closes the cancel dialog; the download goes on
  ///
  /// In en, this message translates to:
  /// **'Keep downloading'**
  String get continueModelDownload;

  /// Stops the build
  ///
  /// In en, this message translates to:
  /// **'Stop the build'**
  String get stopBuild;

  /// Stops the model download and builds without super-resolution
  ///
  /// In en, this message translates to:
  /// **'Build without super-resolution'**
  String get buildWithoutSuperResolution;

  /// Label before the choice of where super-resolution runs
  ///
  /// In en, this message translates to:
  /// **'Run on'**
  String get superResolutionBackend;

  /// Option: run super-resolution on this computer
  ///
  /// In en, this message translates to:
  /// **'This PC'**
  String get backendLocal;

  /// Explains the Google Colab workflow
  ///
  /// In en, this message translates to:
  /// **'Runs on a free Google Colab GPU. Press \"Enhance on Colab and build\" on the main screen and follow the steps.'**
  String get superResolutionColabNote;

  /// Shown after importing Colab results
  ///
  /// In en, this message translates to:
  /// **'Imported {count} enhanced voices.'**
  String colabImportDone(int count);

  /// Shown when importing Colab results fails
  ///
  /// In en, this message translates to:
  /// **'Import failed: {error}'**
  String colabImportFailed(String error);

  /// Opens the folder in the file manager
  ///
  /// In en, this message translates to:
  /// **'Open folder'**
  String get openFolder;

  /// Colab step 2 title
  ///
  /// In en, this message translates to:
  /// **'Convert on Colab'**
  String get colabStep2Title;

  /// Colab step 2 button
  ///
  /// In en, this message translates to:
  /// **'Open Colab'**
  String get openColab;

  /// Colab step 3 title
  ///
  /// In en, this message translates to:
  /// **'Import the result and build'**
  String get colabStep3Title;

  /// Colab step 3: result file found in Downloads
  ///
  /// In en, this message translates to:
  /// **'Found: {path}'**
  String colabStep3Found(String path);

  /// Colab step 3: how many exported voices are imported
  ///
  /// In en, this message translates to:
  /// **'{done} of {total} voices imported'**
  String colabStep3Imported(int done, int total);

  /// Colab step 3 button
  ///
  /// In en, this message translates to:
  /// **'Import and build'**
  String get importAndBuild;

  /// Colab step 3 button when no result file was found
  ///
  /// In en, this message translates to:
  /// **'Choose file…'**
  String get chooseFile;

  /// Colab step 3 link to pick a different result file
  ///
  /// In en, this message translates to:
  /// **'Choose another file'**
  String get chooseOtherFile;

  /// Main button in Colab mode; opens the step-by-step dialog
  ///
  /// In en, this message translates to:
  /// **'Enhance on Colab and build…'**
  String get colabStart;

  /// Title of the Colab dialog
  ///
  /// In en, this message translates to:
  /// **'Enhance on Google Colab'**
  String get colabWizardTitle;

  /// Position in the Colab dialog
  ///
  /// In en, this message translates to:
  /// **'Step {step} of 2'**
  String colabStepOf(int step);

  /// Colab step 2, item 1
  ///
  /// In en, this message translates to:
  /// **'Press \"Open Colab\" below.'**
  String get colabStep2Open;

  /// Colab step 2, item 2
  ///
  /// In en, this message translates to:
  /// **'In Colab, choose Runtime → Run all.'**
  String get colabStep2Run;

  /// Colab step 2, item 3
  ///
  /// In en, this message translates to:
  /// **'A small \"Choose Files\" button appears under the first cell (Input). Click it and choose sr_input.zip in the output folder.'**
  String get colabStep2Upload;

  /// Colab step 2, item 4
  ///
  /// In en, this message translates to:
  /// **'When it finishes, sr_output.zip is downloaded. Keep the Colab tab open until then.'**
  String get colabStep2Wait;

  /// Colab step 2 when the result was found
  ///
  /// In en, this message translates to:
  /// **'sr_output.zip has been downloaded. Press Next.'**
  String get colabStep2Arrived;

  /// Colab step 3 explanation
  ///
  /// In en, this message translates to:
  /// **'Imports the enhanced voices from sr_output.zip and builds the MPQ files.'**
  String get colabStep3Explain;

  /// Colab step 3 when no result was found
  ///
  /// In en, this message translates to:
  /// **'sr_output.zip was not found in the Downloads folder. Choose it yourself.'**
  String get colabStep3NotFound;

  /// Dialog button: previous step
  ///
  /// In en, this message translates to:
  /// **'Back'**
  String get wizardBack;

  /// Dialog button: next step
  ///
  /// In en, this message translates to:
  /// **'Next'**
  String get wizardNext;
}

class _AppLocalizationsDelegate
    extends LocalizationsDelegate<AppLocalizations> {
  const _AppLocalizationsDelegate();

  @override
  Future<AppLocalizations> load(Locale locale) {
    return SynchronousFuture<AppLocalizations>(lookupAppLocalizations(locale));
  }

  @override
  bool isSupported(Locale locale) =>
      <String>['de', 'en', 'fr', 'ja', 'sv'].contains(locale.languageCode);

  @override
  bool shouldReload(_AppLocalizationsDelegate old) => false;
}

AppLocalizations lookupAppLocalizations(Locale locale) {
  // Lookup logic when only language code is specified.
  switch (locale.languageCode) {
    case 'de':
      return AppLocalizationsDe();
    case 'en':
      return AppLocalizationsEn();
    case 'fr':
      return AppLocalizationsFr();
    case 'ja':
      return AppLocalizationsJa();
    case 'sv':
      return AppLocalizationsSv();
  }

  throw FlutterError(
    'AppLocalizations.delegate failed to load unsupported locale "$locale". This is likely '
    'an issue with the localizations generation tool. Please file an issue '
    'on GitHub with a reproducible sample app and the gen-l10n configuration '
    'that was used.',
  );
}

/// Build step identifiers for localization
enum BuildStepKey {
  /// Downloading the super-resolution model (streamName: the engine).
  downloadingModel,
  initializing,
  extractingBinaries,
  findingStreamFiles,
  extractingStream,
  convertingVagFiles,
  enhancingAudio,
  waitingForColab,
  convertingToMp3,
  creatingMpq,
  cleaningUp,
  complete,
  cancelled,
}

/// Build error identifiers for localization
enum BuildErrorKey {
  smpqNotFound,
  noStreamFiles,
  outputDirectoryNotFound,

  /// BuildProgress.error has the cause.
  modelDownloadFailed,
  unknown,
}

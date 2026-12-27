/// States for the parallel media player machine.
enum MediaState {
  root,
  playing,
  videoRegion,
  videoLoading,
  videoPlaying,
  videoDone,
  audioRegion,
  audioMuted,
  audioUnmuted,
  audioDone,
  paused,
  completed,
}

/// Events for the parallel media player machine.
enum MediaEvent { videoReady, unmute, videoEnd, audioEnd, pause, resume }

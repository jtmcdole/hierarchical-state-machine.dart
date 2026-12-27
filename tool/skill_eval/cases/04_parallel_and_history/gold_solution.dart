import 'package:hierarchical_state_machine/hierarchical_state_machine.dart';

import 'contract.dart';

/// Builds the parallel media player blueprint with deep history pause/resume
/// and orthogonal region completion.
MachineBlueprint<MediaState, MediaEvent> buildMediaBlueprint() =>
    MachineBlueprint<MediaState, MediaEvent>(
      name: 'MediaPlayer',
      root: .composite(
        id: .root,
        initial: .playing,
        children: [
          .parallel(
            id: .playing,
            on: {.pause: .to(target: .paused)},
            completion: [.to(target: .completed)],
            children: [
              .composite(
                id: .videoRegion,
                initial: .videoLoading,
                children: [
                  .composite(
                    id: .videoLoading,
                    on: {.videoReady: .to(target: .videoPlaying)},
                  ),
                  .composite(
                    id: .videoPlaying,
                    on: {.videoEnd: .to(target: .videoDone)},
                  ),
                  .finish(id: .videoDone),
                ],
              ),
              .composite(
                id: .audioRegion,
                initial: .audioMuted,
                children: [
                  .composite(
                    id: .audioMuted,
                    on: {.unmute: .to(target: .audioUnmuted)},
                  ),
                  .composite(
                    id: .audioUnmuted,
                    on: {.audioEnd: .to(target: .audioDone)},
                  ),
                  .finish(id: .audioDone),
                ],
              ),
            ],
          ),
          .composite(
            id: .paused,
            on: {.resume: .to(target: .playing, history: .deep)},
          ),
          .composite(id: .completed),
        ],
      ),
    );

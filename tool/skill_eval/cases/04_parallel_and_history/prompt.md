# Case 04: Orthogonal Parallel Regions, `.finish` Completion, and `.deep` History

Implement `buildMediaBlueprint` in `lib/solution.dart` matching
`lib/contract.dart` (do not modify `lib/contract.dart`).

## Requirements

- Root composite state `MediaState.root` starts in `MediaState.playing`.
- `playing` is a `.parallel` state with two orthogonal regions:
  - `videoRegion` (`initial: .videoLoading`):
    - `videoLoading` transitions to `videoPlaying` on `MediaEvent.videoReady`.
    - `videoPlaying` transitions to `videoDone` (`.finish`) on
      `MediaEvent.videoEnd`.
    - `videoDone` is a `.finish` state.
  - `audioRegion` (`initial: .audioMuted`):
    - `audioMuted` transitions to `audioUnmuted` on `MediaEvent.unmute`.
    - `audioUnmuted` transitions to `audioDone` (`.finish`) on
      `MediaEvent.audioEnd`.
    - `audioDone` is a `.finish` state.
- `playing` transitions to `paused` on `MediaEvent.pause`, and has a
  `completion:` transition targeting `completed` once both regions reach
  `.finish`.
- `paused` transitions back to `playing` on `MediaEvent.resume` using
  `history: .deep` so both regions restore their previous active substates.
- `completed` is a leaf state.
- Use `package:hierarchical_state_machine` v4.0 dot-shorthand syntax.

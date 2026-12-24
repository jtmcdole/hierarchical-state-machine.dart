// Copyright 2022 Google LLC
//
// Licensed under the Apache License, Version 2.0 (the "License");
// you may not use this file except in compliance with the License.
// You may obtain a copy of the License at
//
//      http://www.apache.org/licenses/LICENSE-2.0
//
// Unless required by applicable law or agreed to in writing, software
// distributed under the License is distributed on an "AS IS" BASIS,
// WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either express or implied.
// See the License for the specific language governing permissions and
// limitations under the License.

/// A hierarchical state machine (HSM) implementation for dart.
library;

// Public API
export 'src/machine.dart'
    show
        // Runtime state
        Machine,
        HsmState,
        StateType,
        StateTypeExtension,
        MachineObserver,
        PrintObserver,
        // Runtime functions and data
        StateFunction,
        ActivityFunction,
        CancellationToken,
        GuardFunction,
        ActionFunction,
        HistoryType,
        TransitionKind,
        // Blueprint States (standard <S, E> aliases + typed Port* classes)
        MachineBlueprint,
        PortMachineBlueprint,
        MachineBlueprintX,
        BasicBlueprint,
        PortBasicBlueprint,
        BasicBlueprintHelpers,
        CompositeBlueprint,
        PortCompositeBlueprint,
        CompositeBlueprintX,
        ParallelBlueprint,
        PortParallelBlueprint,
        ParallelBlueprintX,
        ChoiceBlueprint,
        PortChoiceBlueprint,
        ChoiceBlueprintX,
        JunctionBlueprint,
        PortJunctionBlueprint,
        JunctionBlueprintX,
        ForkBlueprint,
        PortForkBlueprint,
        ForkBlueprintX,
        JoinBlueprint,
        PortJoinBlueprint,
        JoinBlueprintX,
        FinalBlueprint,
        PortFinalBlueprint,
        TerminateBlueprint,
        PortTerminateBlueprint,
        // Blueprint Handlers (standard aliases + typed Port* classes)
        TransitionBlueprint,
        PortTransitionBlueprint,
        TransitionBlueprintX,
        BorderTransitionBlueprint,
        PortBorderTransitionBlueprint,
        BorderTransitionBlueprintX,
        DefaultTransitionBlueprint,
        PortDefaultTransitionBlueprint,
        DefaultTransitionBlueprintX,
        CompletionBlueprint,
        PortCompletionBlueprint,
        CompletionBlueprintX,
        DefaultCompletionBlueprint,
        PortDefaultCompletionBlueprint,
        DefaultCompletionBlueprintX,
        AfterBlueprint,
        PortAfterBlueprint,
        AfterBlueprintX,
        HistoryDefaultBlueprint,
        PortHistoryDefaultBlueprint,
        HistoryDefaultBlueprintX,
        ForkTransitionBlueprint,
        PortForkTransitionBlueprint,
        ForkTransitionBlueprintX,
        // Blueprint validation errors
        ValidationError,
        DuplicateStateIdError,
        MissingStateError,
        InvalidInitialStateError,
        InvalidRegionError,
        ForkValidationError,
        JoinValidationError,
        BorderPointValidationError,
        TransitionError,
        InvalidRootError,
        // Serialization
        Serializer,
        FingerprintException;

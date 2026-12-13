## 3.0.0

> Note: This release has breaking changes.

 - **REFACTOR**: remove dead pre-blueprint helpers and polish Dart 3.10 idioms ([#28](https://github.com/jtmcdole/hierarchical-state-machine.dart/issues/28)). ([e6a31448](https://github.com/jtmcdole/hierarchical-state-machine.dart/commit/e6a314488e6cd8b449f14dc9d99dac4ec20c3dfa))
 - **FIX**: harden composite LCA reset, terminate cleanup, serializer validation, and release tagging ([#54](https://github.com/jtmcdole/hierarchical-state-machine.dart/issues/54)). ([538162c1](https://github.com/jtmcdole/hierarchical-state-machine.dart/commit/538162c1817e4008a0314ef03fcbd317f9ab0ef2))
 - **FIX**(serializer,plantuml): tighten decode invariants and harden PlantUML aliases ([#50](https://github.com/jtmcdole/hierarchical-state-machine.dart/issues/50)). ([6290642d](https://github.com/jtmcdole/hierarchical-state-machine.dart/commit/6290642dac3a81e5e44dbdad67938c153bd85cca))
 - **FIX**(runtime): fix nested parallel reopens, conflict check, stop teardown, and junction hot path ([#49](https://github.com/jtmcdole/hierarchical-state-machine.dart/issues/49)). ([5db4bd24](https://github.com/jtmcdole/hierarchical-state-machine.dart/commit/5db4bd24698df247aaf3dd3c9a9f3ed6c9dba5f5))
 - **FIX**(serializer): accept legacy v2.4.0 fingerprints and tighten decode invariants ([#45](https://github.com/jtmcdole/hierarchical-state-machine.dart/issues/45)). ([e856f31b](https://github.com/jtmcdole/hierarchical-state-machine.dart/commit/e856f31b311575dad5b31ed6752ffdcf86a4f6cf))
 - **FIX**(runtime,compiler): fix compound lookahead, join barriers, teardown, and hot-path perf ([#44](https://github.com/jtmcdole/hierarchical-state-machine.dart/issues/44)). ([f3cdc1ae](https://github.com/jtmcdole/hierarchical-state-machine.dart/commit/f3cdc1aec42ed2dbbeee0bce6144830aae0bcf89))
 - **FIX**(plantuml): alias non-identifier ids and emit initial after children ([#33](https://github.com/jtmcdole/hierarchical-state-machine.dart/issues/33)). ([604d7612](https://github.com/jtmcdole/hierarchical-state-machine.dart/commit/604d76125593037f3c8f95ca8e660c167fbed5b0))
 - **FIX**(serializer): parallel active leak, strict encode/decode, parent fingerprint, BFS awaken ([#32](https://github.com/jtmcdole/hierarchical-state-machine.dart/issues/32)). ([ef695e0b](https://github.com/jtmcdole/hierarchical-state-machine.dart/commit/ef695e0bb18e0bde4b64e4fdfbb45d605931f687))
 - **FIX**(runtime): deferred replay errors, FIFO order, observer guards, onExit isActive, FinalState history ([#31](https://github.com/jtmcdole/hierarchical-state-machine.dart/issues/31)). ([2c152043](https://github.com/jtmcdole/hierarchical-state-machine.dart/commit/2c1520433a1fd3be72724d82e0d934da16fd6f19))
 - **FIX**(compiler): duplicate fork ids, multi-transition copyWith, cycle check, kind normalization ([#30](https://github.com/jtmcdole/hierarchical-state-machine.dart/issues/30)). ([17378c37](https://github.com/jtmcdole/hierarchical-state-machine.dart/commit/17378c3782ca32ec793d1f43f32b57030a096492))
 - **FIX**(plantuml): encode multi-transitions and completions, remove dynamic and mutable state ([#16](https://github.com/jtmcdole/hierarchical-state-machine.dart/issues/16)). ([58b46baa](https://github.com/jtmcdole/hierarchical-state-machine.dart/commit/58b46baa5bc0156b97430faba2cf84182840cca9))
 - **FIX**(compiler,runtime): compiler validation and UML/PSSM state runtime fixes ([#24](https://github.com/jtmcdole/hierarchical-state-machine.dart/issues/24)). ([464a4b62](https://github.com/jtmcdole/hierarchical-state-machine.dart/commit/464a4b62e5db3ebc392649b67e7d677ec3d9be81))
 - **FIX**(serializer): validate snapshot links and roll back partial decode mutations ([#23](https://github.com/jtmcdole/hierarchical-state-machine.dart/issues/23)). ([601ed1e9](https://github.com/jtmcdole/hierarchical-state-machine.dart/commit/601ed1e923662f35a2818462ea62edf7d47d9fcf))
 - **FIX**(serializer): make fingerprint calculation synchronous and deduplicate encode hashing ([#22](https://github.com/jtmcdole/hierarchical-state-machine.dart/issues/22)). ([1fbc41e5](https://github.com/jtmcdole/hierarchical-state-machine.dart/commit/1fbc41e5396271f274468fa308741402a360ae54))
 - **FIX**(machine): fix settled timing, empty-stream crash, and throwing observer lock wedge ([#21](https://github.com/jtmcdole/hierarchical-state-machine.dart/issues/21)). ([e6cf0594](https://github.com/jtmcdole/hierarchical-state-machine.dart/commit/e6cf059433714f0f69fd3a1e5a6a54f1b5121683))
 - **FIX**(machine): hold event lock during start and Serializer decode wake-up ([#20](https://github.com/jtmcdole/hierarchical-state-machine.dart/issues/20)). ([00f1357c](https://github.com/jtmcdole/hierarchical-state-machine.dart/commit/00f1357ca8d9646ed7e95ff2b53fc6d538801530))
 - **FIX**(machine): make stop and terminate one-shot, drain queue, and clear state ([#19](https://github.com/jtmcdole/hierarchical-state-machine.dart/issues/19)). ([520932f1](https://github.com/jtmcdole/hierarchical-state-machine.dart/commit/520932f142a7f033627ef718e1be00d7a57fc44e))
 - **FEAT**(join): add JoinBlueprint orthogonal synchronization pseudostate ([#40](https://github.com/jtmcdole/hierarchical-state-machine.dart/issues/40)). ([93b2b37d](https://github.com/jtmcdole/hierarchical-state-machine.dart/commit/93b2b37dfb4bba0a6c0637ce83c6912b5bc3a42c))
 - **FEAT**(junction): add JunctionBlueprint with static compound-transition lookahead ([#39](https://github.com/jtmcdole/hierarchical-state-machine.dart/issues/39)). ([25c2f27c](https://github.com/jtmcdole/hierarchical-state-machine.dart/commit/25c2f27ce927e8b1f526a64f57edb4ec5179d227))
 - **FEAT**(history): add shallowHistoryDefault and deepHistoryDefault transitions ([#38](https://github.com/jtmcdole/hierarchical-state-machine.dart/issues/38)). ([394e0e95](https://github.com/jtmcdole/hierarchical-state-machine.dart/commit/394e0e9520b06d303830355abed791e737704313))
 - **FEAT**(timers): add AfterBlueprint time events on Composite and Parallel states ([#37](https://github.com/jtmcdole/hierarchical-state-machine.dart/issues/37)). ([2270fa0f](https://github.com/jtmcdole/hierarchical-state-machine.dart/commit/2270fa0fce0c1549c62bd332e06bb2d07e357a84))
 - **FEAT**(activity): add cancelable doActivity and CancellationToken ([#36](https://github.com/jtmcdole/hierarchical-state-machine.dart/issues/36)). ([ba2e9be6](https://github.com/jtmcdole/hierarchical-state-machine.dart/commit/ba2e9be6d0d327f3893cc751d9dc4b18ad96d3a9))
 - **FEAT**(machine): provide Serializer<S,E> from machine ([#4](https://github.com/jtmcdole/hierarchical-state-machine.dart/issues/4)). ([96cdeb55](https://github.com/jtmcdole/hierarchical-state-machine.dart/commit/96cdeb559fc6f271022d7f844d7239a972a27bff))
 - **FEAT**(machine): provide Serializer<S,E> from machine. ([8e30a7e7](https://github.com/jtmcdole/hierarchical-state-machine.dart/commit/8e30a7e759f2f2cd22d0dc1ee4b8ad3a885b6c14))
 - **DOCS**: update guides, PSSM deviations table, and conformance tests for 3.0.0 ([#41](https://github.com/jtmcdole/hierarchical-state-machine.dart/issues/41)). ([2ad3bd83](https://github.com/jtmcdole/hierarchical-state-machine.dart/commit/2ad3bd830cc12e1b39fb91eec2d4aa46bf508d01))
 - **DOCS**(specs): add UML 2.5.1 and PSSM 1.0 Markdown specs, ignore PDFs ([#26](https://github.com/jtmcdole/hierarchical-state-machine.dart/issues/26)). ([d5ff778f](https://github.com/jtmcdole/hierarchical-state-machine.dart/commit/d5ff778fe33331adc38fc71e180f69184fe69d09))
 - **BREAKING** **FEAT**: add const transition blueprints, simplify eventless generics, validate initialAction ([#48](https://github.com/jtmcdole/hierarchical-state-machine.dart/issues/48)). ([182c20e1](https://github.com/jtmcdole/hierarchical-state-machine.dart/commit/182c20e14079f2007d5413f37d9878680e149603))
 - **BREAKING** **FEAT**: lock 3.0.0 API (DefaultCompletionBlueprint, onAsyncError, Duration.to, ChoiceBlueprint.transitions) ([#43](https://github.com/jtmcdole/hierarchical-state-machine.dart/issues/43)). ([d2fffb3b](https://github.com/jtmcdole/hierarchical-state-machine.dart/commit/d2fffb3bfcc673b2de61590acab5f2bbba9eddde))
 - **BREAKING** **FEAT**(completion): pooled completion priority, simple-state completion, root FinalState halt, upward local completion ([#35](https://github.com/jtmcdole/hierarchical-state-machine.dart/issues/35)). ([8231f33a](https://github.com/jtmcdole/hierarchical-state-machine.dart/commit/8231f33a2182e1e78b9ee60d02aa92be4a0193de))
 - **BREAKING** **FEAT**(parallel): add ParallelBlueprint.defer, 2-phase conflict resolution, and PSSM Deferred 004 ([#34](https://github.com/jtmcdole/hierarchical-state-machine.dart/issues/34)). ([a21ffa55](https://github.com/jtmcdole/hierarchical-state-machine.dart/commit/a21ffa55025c3d777b13f88cd5649f9bd6c17281))
 - **BREAKING** **FEAT**: seal BasicBlueprint, lock final classes, immutable path, drop onEventDropped ([#29](https://github.com/jtmcdole/hierarchical-state-machine.dart/issues/29)). ([5916cc4b](https://github.com/jtmcdole/hierarchical-state-machine.dart/commit/5916cc4b67d6ec4f81df89c417b266939d875086))

## 2.4.0

 - **FIX**: allow duplicate events with guards in blueprint (#15).
 - **FIX**: flutter's pinning of meta... (#12).
 - **FEAT**(machine): provide Serializer<S,E> from machine.
 - **FEAT**: add copyWith() functionality to blueprints (#16).
 - **FEAT**: serialization and deserialization of machines (#11).
 - **FEAT**: Export blueprints for rendering with PlantUML (#9).

# Hierarchial State Machine

## 2.3.0

* feat: copyWith() extensions to blueprints
* feat: find / replace extensions for machine & state blueprints.

## 2.2.2

* fix: allow duplicate events with guards in blueprint.

## 2.2.1

* reduce dependency version for flutter stable

## 2.2.0

* serialization and deserialization of machines
* internal: moved event numbering to each machine instance.

## 2.1.1

* pub.dev points are annoying

## 2.1.0

* Optional library to produce plantuml diagrams.
* `.to()` constructor for all transition blueprints.
* All `dynamic` -> `Object?` (should be non-breaking)
* `StateType` for runtime identification.
* Documentation updates.

## 2.0.0

2.0.0: PSSM Update

* Event Deferrals
* Fork, Choice, Terminate, and Final Psuedo states
* Deep and Shallow history
* Blueprints for cleaner composition
* Validation before starting an invalid machine
* Performance boost by precalculating all LCAs, state chains, and more.

## 1.0.0

Increased version number to 1.0 as the package is fairly stable.

## 0.0.2

* Update deps for dart 3.0

## 0.0.1

* Early release publishing

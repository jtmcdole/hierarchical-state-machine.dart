<!-- page 1 -->

# **14 StateMachines** 

## **14.1 Summary** 

The StateMachines package defines a set of concepts that can be used for modeling discrete event-driven Behaviors using a finite state-machine formalism. In addition to expressing the Behavior of parts of a system (e.g., the Behavior of Classifier instances), state machines can also be used to express the valid interaction sequences, called _protocols_ , for parts of a system. These two kinds of StateMachines are referred to as _behavior state machines_ and _protocol state machines_ respectively. 

The specific form of finite state automata used in UML is based on an object-oriented variant of David Harel’s _statecharts_ formalism. (However, readers who are familiar with that formalism should note that there is a small number of semantic differences that distinguish the UML version from the original.) 

## **14.2 Behavior StateMachines** 

### **14.2.1 Summary** 

Behavior StateMachines can be used to specify any of the following: 

- The classifierBehavior of an active Class. 

- An ownedBehavior of a BehavioredClassifier that is not the classifierBehavior of that BehavioredClassifier. 

- A stand-alone Behavior, that is, one that does not have a corresponding BehavioredClassifier. 

- A method corresponding to a BehavioralFeature (i.e., an Operation or a Reception). 

**305** 

Unified Modeling Language 2.5.1

---

<!-- page 2 -->

### **14.2.2 Abstract Syntax** 



<!-- Start of picture text -->
Behavior «enumeration» PseudostateKind<br>TransitionKind initial<br>internal deepHistory<br>local shallowHistory<br>+ submachine StateMachine external join<br>0..1 forkjunction<br>{subsets namespace} choice<br>+ stateMachine entryPoint<br>0..1 exitPointterminate<br>Namespace<br>0..1 {subsets namespace}+ stateMachine<br>{subsets ownedMember}<br>+ region 1..*<br>{subsets namespace} {subsets namespace}<br>+ container Region + container<br>NamedElement 0..1 1<br>* + region{subsets ownedMember}<br>* + subvertex{subsets ownedMember} {subsets ownedMember}{readOnly} + transition *<br>Vertex 1+ target+ source + /incoming+ /outgoing{readOnly}* + kind : TransitionKind = external Transition {subsets owner}+ transition0..1<br>1 *<br>{subsets owner} {subsets context}<br>+ transition 0..1 0..1 + transition<br>+ connectionPointReference {subsets ownedElement}+ trigger * 0..1 + guard{subsets ownedRule}<br>ConnectionPointReference<br>0..1 Trigger Constraint<br>+ connectionPointReference0..1 {subsets ownedElement}+ deferrableTrigger * 0..1 + stateInvariant{subsets ownedRule}<br>+ connection *<br>{subsets ownedMember} {subsets Namespace<br>{subsets ownedMember}+ connectionPoint * * + entry * + exit {subsets namespace} + state 0..1 namespace}+ state 0..1 {subsets owner}+ state 0..1 + effect{subsets ownedElement}<br>+ kind : PseudostateKind Pseudostate = initia {subsets ownedMember}*+ connectionPoint + state0..1 + /isComposite : Boolean {readOnly}+ /isOrthogonal : Boolean {readOnly} State {subsets context}0..1 Behavior<br>{subsets namespace} + /isSimple : Boolean {readOnly} + owningState<br>+ /isSubmachineState : Boolean {readOnly} 0..1<br>{subsets owner} {subsets ownedElement}<br>+ submachineState + state + entry<br>* 0..1 0..1<br>{subsets owner} {subsets ownedElement}<br>+ state + exit<br>0..1 0..1<br>{subsets owner} {subsets ownedElement}<br>+ state + doActivity<br>0..1 0..1<br>FinalState<br><!-- End of picture text -->

**Figure 14.1  Behavior StateMachines** 

### **14.2.3 Semantics** 

#### **14.2.3.1 StateMachine** 

A _behavior_ StateMachine comprises one or more Regions, each Region containing a graph (possibly hierarchical) comprising a set of Vertices interconnected by arcs representing Transitions. State machine execution is triggered by appropriate Event occurrences. A particular execution of a StateMachine is represented by a set of valid path traversals through one or more Region graphs, triggered by the dispatching of an Event occurrence that _match_ active Triggers in these graphs. The rules for matching Triggers are described below. In the course of such a traversal, a StateMachine instance may execute a potentially complex sequence of Behaviors associated with the particular elements of the graphs that are being traversed (transition effects, state entry and state exit Behaviors, etc.) 

If the StateMachine has a kind of BehavioredClassifier context, then that Classifier defines which Signal and CallEvent triggers are applicable to that StateMachine, and which Features are available to the Behaviors owned by the StateMachine. Signal Triggers and CallEvent Triggers for the StateMachine are defined according to the Receptions and Operations of this Classifier respectively. These Features may be used to define message event Triggers of the StateMachine. 

If the StateMachine has no BehavioredClassifier context (i.e., it is a stand-alone Behavior), then its Triggers do not need to be tied to any Receptions or Operations of some Classifier. For example, such a StateMachine might be defined as a 

**306** 

Unified Modeling Language 2.5.1

---

<!-- page 3 -->

Template with its Triggers defined as TemplateParameters. Such a StateMachine can then be reused with different context Classifiers by binding appropriate CallEvent or SignalEvent Triggers to these TemplateParameters. 

In situations where a StateMachine specifies the method of a BehavioralFeature (Operation or Reception), the Parameters of the StateMachine shall match the Parameters of the BehavioralFeature (see sub clause <u>13.2.3). This is the</u> means by which the StateMachine execution accesses the Parameters of the BehavioralFeature. Otherwise, the method by which an executing StateMachine instance accesses the dispatched Event occurrence and its associated data is not defined (see Clause <u>13).</u> 

By definition, invocations of StateMachine executions result in triggered effects (see sub clause 13.3.3) and, hence, there is an associated event pool with such an execution. The event pool for a StateMachine execution belongs to either its context Classifier object or, if the StateMachine defines a method of a BehavioralFeature, to the instance of the Classifier owning the BehavioralFeature. 

Due to its event-driven nature, a StateMachine execution is either _in transit_ or _in state_ , alternating between the two. It is in transit when an event is dispatched that matches at least one of its associated Triggers. While in transit, it may execute a number of Behaviors associated with the paths it is taking. 

**NOTE.** A StateMachine execution may be executing Behaviors even when it has settled in a stable state configuration, in cases where there are doActivity Behaviors associated with its active state configuration. 

#### **14.2.3.2 Regions** 

A Region denotes a behavior fragment that may execute concurrently with its orthogonal Regions. Two or more Regions are orthogonal to each other if they are either owned by the same State or, at the topmost level, by the same StateMachine. A Region becomes _active_ (i.e., it begins executing) either when its owning State is entered or, if it is directly owned by a StateMachine (i.e., it is a top level Region), when its owning StateMachine starts executing. Each Region owns a set of Vertices and Transitions, which determine the behavioral flow within that Region. It may have its own **initial** Pseudostate as well as its own FinalState. 

A _default activation_ of a Region occurs if the Region is entered implicitly, that is, it is not entered through an incoming Transition that terminates on one of its component Vertices (e.g., a State or a **history** Pseudostate), but either 

- through a ( **local** or **external** ) Transition that terminates on the containing State or, 

- in case of a top level Region, when the StateMachine starts executing. 

_Default activation_ means that execution starts with the Transition originating from the **initial** Pseudostate of the Region, if one is defined. However, no specific approach is defined if there is no **initial** Pseudostate that exists within the Region. One possible approach is to deem the model ill defined. An alternative is that the Region remains inactive, although the State that contains it is active. In other words, the containing composite State is treated as a simple (leaf) State. 

Conversely, an _explicit activation_ occurs when a Region is entered by a Transition terminating on one of the Region’s contained Vertices. When one Region of an orthogonal State is activated explicitly, this will result in the default activation of all of its orthogonal Regions, unless those Regions are also entered explicitly (multiple orthogonal Regions can be entered explicitly in parallel through Transitions originating from the same **fork** Pseudostate). 

#### **14.2.3.3 Vertices** 

Vertex is an abstract class that captures the common characteristics for a variety of different concrete kinds of nodes in the StateMachine graph (States, Pseudostates, or ConnectionPointReferences). With certain exceptions described below, a Vertex can be the source and/or target of any number of Transitions. The semantics of a Vertex depend on the concrete kind of node it represents. In general, Pseudostates and ConnectionPointReferences are _transitive_ , in the sense that a compound transition execution simply passes through them, arriving on an incoming Transition and leaving on an outgoing Transition without pause. State and FinalState, however, represent _stable_ Vertices, such that, when a StateMachine execution enters them it remains in them until either some Event occurs that triggers a transition that moves it to a different State or the StateMachine is terminated. 

**307** 

Unified Modeling Language 2.5.1

---

<!-- page 4 -->

The semantics of individual types of Vertices are described below. 

#### **14.2.3.4 States** 

A State models a situation in the execution of a StateMachine Behavior during which some invariant condition holds. In most cases this condition is not explicitly defined, but is implied, usually through the name associated with the State. For example, in Figure 14.36, which models the behavior of a telephone unit, the states “Idle” and “Active” represent situations where the telephone is and is not being used, respectively. This example also illustrates the fact that a State need not necessarily represent a fully static situation, as there is clearly some detailed activity occurring in the context of the “Active” state. However, throughout all that activity the telephone remains in use (i.e., “active”). 

#### **14.2.3.4.1 Kinds of States** 

The following kinds of States are distinguished: 

- _simple_ State (isSimple = **true** ) 

- _composite_ State (isComposite = **true** ) 

- _submachine_ State (isSubmachineState = **true** ) 

A simple State has no internal Vertices or Transitions. A composite State contains at least one Region, whereas a submachine State refers to an entire StateMachine, which is, conceptually, deemed to be “nested” within the State. A composite State can be either a simple composite State with exactly one Region or an orthogonal State with multiple Regions (isOrthogonal = **true** ). For example, in Figure 14.9, State “CourseAttempt” is an example of a composite State with a single Region, whereas State “Studying” is a composite State that contains three Regions. 

Any State enclosed within a Region of a composite State is called a _substate_ of that composite State. It is called a _direct substate_ when it is not contained in any other State; otherwise, it is referred to as an _indirect substate_ . 

#### **14.2.3.4.2 State configurations** 

In general, a StateMachine can have multiple Regions, each of which may contain States of its own, some of which may be composites with their own multiple Regions, etc. Consequently, a particular “state” of an executing StateMachine instance is represented by one or more hierarchies of States, starting with the topmost Regions of the StateMachine and down through the composition hierarchy to the simple, or _leaf_ , States. Similarly, we can talk about such a hierarchy of substates within a composite State. This complex hierarchy of States is referred to as a _state configuration_ (of a State or a StateMachine). For example, one valid state configuration for an execution of the StateMachine depicted in Figure 14.9 is: <CourseAttempt - Studying – (Studying::Lab2, Studying::TermProject, Studying::FinalTest)>. An executing StateMachine instance can only be in exactly one state configuration at a time, which is referred to as its _active state configuration_ . StateMachine execution is represented by transitions from one active state configuration to another in response to Event occurrences that match the Triggers of the StateMachine. 

A State is said to be active if it is part of the active state configuration. 

A state configuration is said to be _stable_ when: 

- no further Transitions from that state configuration are enabled and 

- all the entry Behaviors of that configuration, if present, have completed (but not necessarily the doActivity Behaviors of that configuration, which, if defined, may continue executing). 

After it has been created and completed its initial Transition, a StateMachine is always “in” some state configuration. However, because States can be hierarchical and because there can be Behaviors associated with both Transitions and States, “entering” a hierarchical state configuration involves a dynamic process that terminates only after a stable state configuration (as defined above) is reached. This creates some potential ambiguity as to precisely when a StateMachine is “in” a particular state within a state configuration. The rules for when a StateMachine is deemed to be “in” a State and when it is deemed to have “left” a State are described below in the sections “Entering a State” and “Exiting a State respectively. 

**308** 

Unified Modeling Language 2.5.1

---

<!-- page 5 -->

A configuration is deemed stable even if there are deferred, completion, or any other types of Event occurrences pending in the event pool of that StateMachine 

#### **14.2.3.4.3 State entry, exit, and doActivity Behaviors** 

A State may have an associated entry Behavior. This Behavior, if defined, is executed whenever the State is entered through an **external** Transition. In addition, a State may also have an associated exit Behavior, which, if defined, is executed whenever the State is exited. 

A State may also have an associated doActivity Behavior. This Behavior commences execution when the State is entered (but only after the State entry Behavior has completed) and executes concurrently with any other Behaviors that may be associated with the State, until: 

- it completes (in which case a completion event is generated) or 

- the State is exited, in which case execution of the doActivity Behavior is aborted. 

The execution of a doActivity Behavior of a State is not affected by the firing of an **internal** Transition of that State. 

#### **14.2.3.4.4 State history** 

The concept of State _history_ was introduced by David Harel in the original statechart formalism. It is a convenience concept associated with Regions of composite States whereby a Region keeps track of the state configuration it was in when it was last exited. This allows easy return to that same state configuration, if desired, the next time the Region becomes active (e.g., after returning from handling an interrupt), or if there is a **local** Transition that returns to its history. This is achieved simply by terminating a Transition on the desired type of history Pseudostate inside the Region. The advantage provided by this facility is that it eliminates the need for users to explicitly keep track of history in cases where this type of behavior is desired, which can result in significantly simpler state machine models. 

Two types of history Pseudostates are provided. _Deep history_ ( **deepHistory** ) represents the _full_ state configuration of the most recent visit to the containing Region. The effect is the same as if the Transition terminating on the **deepHistory** Pseudostate had, instead, terminated on the innermost State of the preserved state configuration, including execution of all entry Behaviors encountered along the way. _Shallow history_ ( **shallowHistory** ) represents a return to only the _topmost substate_ of the most recent state configuration, which is entered using the default entry rule. 

In cases where a Transition terminates on a history Pseudostate when the State has not been entered before (i.e., no prior history) or it had reached its FinalState, there is an option to force a transition to a specific substate, using the _default history mechanism_ . This is a Transition that originates in the history Pseudostate and terminates on a specific Vertex (the _default history state_ ) of the Region containing the history Pseudostate. This Transition is only taken if execution leads to the history Pseudostate and the State had never been active before. Otherwise, the appropriate history entry into the Region is executed (see above). If no default history Transition is defined, then standard default entry of the Region is performed as explained below. 

#### _Deferred Events_ 

A State may specify a set of Event types that may be deferred in that State. This means that Event occurrences of those types will not be dispatched as long as that State remains active. Instead, these Event occurrences remain in the event pool until: 

- a state configuration is reached where these Event types are no longer deferred or, 

- if a deferred Event type is used explicitly in a Trigger of a Transition whose source is the deferring State (i.e., a kind of override option). 

An Event may be deferred by a composite State or submachine States, in which case it remains deferred as long as the composite State remains in the active configuration. 

#### **14.2.3.4.5 Entering a State** 

The semantics of entering a State depend on the type of State and the manner in which it is entered. However, in all cases, the entry Behavior of the State is executed (if defined) upon entry, but only after any effect Behavior associated 

**309** 

Unified Modeling Language 2.5.1

---

<!-- page 6 -->

with the incoming Transition is completed. Also, if a doActivity Behavior is defined for the State, this Behavior commences execution immediately after the entry Behavior is executed. It executes concurrently with any subsequent Behaviors associated with entering the State, such as the entry Behaviors of substates entered as part of the same compound transition. 

The above description fully covers the case of simple States. For composite States with a single Region the following alternatives exist: 

- _Default entry_ : This situation occurs when the composite State is the direct target of a Transition (graphically, this is indicated by an incoming Transition that terminates on the outside edge of the composite State). After executing the entry Behavior and forking a possible doActivity Behavior execution, if an **initial** Pseudostate is defined, State entry continues from that Vertex via its outgoing Transition (known as the default Transition of the State). If no **initial** Pseudostate is defined, there is no single approach defined. One alternative is to treat such a model as ill formed. A second alternative is to treat the composite State as a simple State, terminating the traversal on that State despite its internal parts. 

- _Explicit entry_ : If the incoming Transition or its continuations terminate on a directly contained substate of the composite State, then that substate becomes active and its entry Behavior is executed after the execution of the entry Behavior of the containing composite State. This rule applies recursively if the Transition terminates on an indirect (deeply nested) substate. 

- _Shallow history entry_ : If the incoming Transition terminates on a **shallowHistory** Pseudostate of a Region of the composite State, the active substate becomes the substate that was most recently active prior to this entry, unless: 

   - the most recently active substate is the FinalState, or 

   - this is the first entry into this State. 

   - In the latter two cases, if a default shallow history Transition is defined originating from the **shallowHistory** Pseudostate, it will be taken. Otherwise, default State entry is applied. 

- _Deep history entry_ : The rule for this case is the same as for shallow history except that the target Pseudostate is of type **deepHistory** and the rule is applied recursively to all levels in the active state configuration below this one. 

- _Entry point entry_ : If a Transition enters a composite State through an **entryPoint** Pseudostate, then the effect Behavior associated with the outgoing Transition originating from the entry point and penetrating into the State (but after the entry Behavior of the composite State has been executed). 

If the composite State is also an orthogonal State with multiple Regions, each of its Regions is also entered, either by default or explicitly. If the Transition terminates on the edge of the composite State (i.e., without entering the State), then all the Regions are entered using the default entry rule above. If the Transition explicitly enters one or more Regions (in case of a fork), these Regions are entered explicitly and the others by default. 

Regardless of how a State is entered, the StateMachine is deemed to be “in” that State even before any entry Behavior or effect Behavior (if defined) of that State start executing. 

#### **14.2.3.4.6 Exiting a State** 

When exiting a State, regardless of whether it is simple or composite, the final step involved in the exit, _after all other Behaviors associated with the exit are completed_ , is the execution of the exit Behavior of that State. If the State has a doActivity Behavior that is still executing when the State is exited, that Behavior is aborted _before_ the exit Behavior commences execution. 

When exiting from a composite State, exit commences with the innermost State in the active state configuration. This means that exit Behaviors are executed in sequence starting with the innermost active State. If the exit occurs through an **exitPoint** Pseudostate, then the exit Behavior of the State is executed after the effect Behavior of the Transition terminating on the exit point. 

**310** 

Unified Modeling Language 2.5.1

---

<!-- page 7 -->

When exiting from an orthogonal State, each of its Regions is exited. After that, the exit Behavior of the State is executed. 

Regardless of how a State is exited, the StateMachine is deemed to have “left” that State only after the exit Behavior (if defined) of that State has completed execution. 

#### _Encapsulated composite States_ 

In some modeling situations, it is useful to encapsulate a composite State, by not allowing Transitions to penetrate directly into the State to terminate on one of its internal Vertices. (One common use case for this is when the internals of a State in an abstract Classifier are intended to be specified differently in different subtype refinements of the abstract Classifier.) Despite the encapsulation, it is often necessary to bind the internal elements of the composite State with incoming and outgoing Transitions. This is done by means of entry and exit points, which are realized via the **entryPoint** and **exitPoint** Pseudostates. 

_Entry points_ represent termination points (sources) for incoming Transitions and origination points (targets) for Transitions that terminate on some internal Vertex of the composite State. In effect, the latter is a continuation of the **external** incoming Transition, with the proviso that the execution of the entry Behavior of the composite State (if defined) occurs between the effect Behavior of the incoming Transition and the effect Behavior of the outgoing Transition. If there is no outgoing Transition inside the composite State, then the incoming Transition simply performs a default State entry. 

Exit points are the inverse of entry points. That is, Transitions originating from a Vertex within the composite State can terminate on the exit point. In a well-formed model, such a Transition should have a corresponding **external** Transition outgoing from the same exit point, representing a continuation of the terminating Transition. If the composite State has an exit Behavior defined, it is executed after any effect Behavior of the incoming inside Transition and before any effect Behavior of the outgoing **external** Transition. 

#### **14.2.3.4.7 Submachine States and submachines** 

Submachines are a means by which a single StateMachine specification can be reused multiple times. They are similar to encapsulated composite States in that they need to bind incoming and outgoing Transitions to their internal Vertices. However, whereas encapsulated composite States and their internals are contained within the StateMachine in which they are defined, submachines are, like programming language macros, distinct Behavior specifications, which may be defined in a different context than the one where they are used (invoked). Consequently, they require a more complex binding. This is achieved through the concept of _submachine State_ (i.e., States with isSubmachineState = **true** ), which represent references to corresponding submachine StateMachines. The concept of ConnectionPointReference is provided to support binding between the submachine State and the referenced StateMachine. A ConnectionPointReference represents a point on the submachine State at which a Transition either terminates or originates. That is, they serve as targets for incoming Transitions to submachine States, as well as sources for outgoing Transitions from submachine States. Each ConnectionPointReference is matched by a corresponding entry or exit point in the referenced submachine StateMachine. This provides the necessary binding mechanism between the submachine invocation and its specification. 

A submachine State implies a macro-like insertion of the specification of the corresponding submachine StateMachine. It is, therefore, semantically equivalent to a composite State. The Regions of the submachine StateMachine are the Regions of the composite State. The entry, exit, and effect Behaviors and **internal** Transitions are defined as contained in the submachine State. 

**NOTE.** Each submachine State represents a distinct instantiation of a submachine, even when two or more submachine States reference the same submachine. 

A submachine StateMachine can be entered via its default ( **initial** ) Pseudostate or via any of its entry points (i.e., it may imply entering a non-orthogonal or an orthogonal composite State with Regions). Entering via the **initial** Pseudostate has the same meaning as for ordinary composite States. An entry point is equivalent to a **junction** Pseudostate ( **fork** in cases where the composite State is orthogonal): Entering via an entry point implies that the entry Behavior of the composite state is executed, followed by the Transition from the entry point to the target Vertex within the composite State. Any guards associated with these entry point Transitions must evaluate to **true** in order for the specification to be well formed. 

**311** 

Unified Modeling Language 2.5.1

---

<!-- page 8 -->

Similarly, a submachine Statemachine can be exited as a result of: 

- reaching its FinalState, 

- triggering of a group Transition originating from a submachine State, or 

- via any of its exit points. 

Exiting via a FinalState or by a group Transition has the same meaning as for ordinary composite States. 

#### **14.2.3.5 ConnectionPointReference** 

As noted above, a connection point reference represents a usage (as part of a submachine State) of an entry/exit point defined in the StateMachine referenced by the submachine State. Connection point references of a submachine State can be used as sources/targets of Transitions. They represent entries into or exits out of the submachine StateMachine referenced by the submachine State. 

Connection point references are sources/targets of Transitions implying exits out of/entries into the submachine StateMachine referenced by a submachine State. 

An entry point connection point reference as the target of a Transition implies that the target of the Transition is the **entryPoint** Pseudostate as defined in the submachine of the submachine State. As a result, the Regions of the submachine StateMachine are entered through the corresponding **entryPoint** Pseudostates. 

An exit point connection point reference as the source of a Transition implies that the source of the Transition is the exit point Pseudostate as defined in the submachine of the submachine State that has the exit point connection point defined. When a Region of the submachine StateMachine reaches the corresponding exit point, the submachine state is exited via this exit point. 

#### **14.2.3.6 FinalState** 

FinalState is a special kind of State signifying that the enclosing Region has completed. Thus, a Transition to a FinalState represents the completion of the behaviors of the Region containing the FinalState. 

#### **14.2.3.7 Pseudostate and PseudostateKind** 

A Pseudostate is an abstraction that encompasses different types of transient Vertices in the StateMachine graph. Pseudostates are generally used to chain multiple Transitions into more complex _compound transitions_ (see below). For example, by combining a Transition entering a **fork** Pseudostate with a set of Transitions exiting that Pseudostate, we get a compound Transition that can enter a set of orthogonal Regions. 

The specific semantics of a Pseudostate depend on the kind of Pseudostate, which is defined by its kind attribute of type PseudostateKind. The following describes the different kinds and their semantics: 

- **initial** - An **initial** Pseudostate represents a starting point for a Region; that is, it is the point from which execution of its contained behavior commences when the Region is entered via default activation. It is the source for at most one Transition, which may have an associated effect Behavior, but not an associated trigger or guard. There can be at most one **initial** Vertex in a Region. 

- **deepHistory** – This type of Pseudostate is a kind of variable that represents the most recent active state configuration of its owning Region. As explained above, a Transition terminating on this Pseudostate implies restoring the Region to that same state configuration, but with all the semantics of entering a State (see the sub clause describing State entry). The entry Behaviors of all States in the restored state configuration are performed in the appropriate order starting with the outermost State. A **deepHistory** Pseudostate can only be defined for composite States and, at most one such Pseudostate can be contained in a Region of a composite State. 

- **shallowHistory** – As explained above, this type of Pseudostate is a kind of variable that represents the most recent active substate of its containing Region, but not the substates of that substate. A Transition terminating on this Pseudostate implies restoring the Region to that substate with all the semantics of entering a State. A 

**312** 

Unified Modeling Language 2.5.1

---

<!-- page 9 -->

single outgoing Transition from this Pseudostate may be defined terminating on a substate of the composite State. This substate is the _default shallow history state_ of the composite State. A **shallowHistory** Pseudostate can only be defined for composite States and, at most one such Pseudostate can be included in a Region of a composite State. 

- **join** – This type of Pseudostate serves as a common target Vertex for two or more Transitions originating from Vertices in different orthogonal Regions. Transitions terminating on a **join** Pseudostate cannot have a guard or a trigger. Similar to junction points in Petri nets, **join** Pseudostates perform a synchronization function, whereby all incoming Transitions have to complete before execution can continue through an outgoing Transition. 

- **fork** – **fork** Pseudostates serve to split an incoming Transition into two or more Transitions terminating on Vertices in orthogonal Regions of a composite State. The Transitions outgoing from a **fork** Pseudostate cannot have a guard or a trigger. 

- **junction** – This type of Pseudostate is used to connect multiple Transitions into compound paths between States. For example, a **junction** Pseudostate can be used to merge multiple incoming Transitions into a single outgoing Transition representing a shared continuation path. Or, it can be used to split an incoming Transition into multiple outgoing Transition segments with different guard Constraints. 

**NOTE.** Such guard Constraints are evaluated _before_ any compound transition containing this Pseudostate is executed, which is why this is referred to as a _static_ conditional branch. 

It may happen that, for a particular compound transition, the configuration of Transition paths and guard values is such that the compound transition is prevented from reaching a valid state configuration. In those cases, the entire compound transition is disabled even though its Triggers are enabled. (As a way of avoiding this situation in some cases, it is possible to associate a predefined guard denoted as “else” with at most one outgoing Transition. This Transition is enabled if all the guards attached to the other Transitions evaluate to false). If more than one guard evaluates to **true** , one of these is chosen. The algorithm for making this selection is not defined. 

- **choice** – This type of Pseudostate is similar to a **junction** Pseudostate (see above) and serves similar purposes, with the difference that the guard Constraints on all outgoing Transitions are evaluated _dynamically_ , when the compound transition traversal reaches this Pseudostate. Consequently, **choice** is used to realize a dynamic conditional branch. It allows splitting of compound transitions into multiple alternative paths such that the decision on which path to take may depend on the results of Behavior executions performed in the same compound transition prior to reaching the choice point. If more than one guard evaluates to **true** , one of the corresponding Transitions is selected. The algorithm for making this selection is not defined. If none of the guards evaluates to **true** , then the model is considered ill formed. To avoid this, it is recommended to define one outgoing Transition with the predefined “else” guard for every **choice** Pseudostate. 

- **entryPoint** – An **entryPoint** Pseudostate represents an entry point for a StateMachine or a composite State that provides encapsulation of the insides of the State or StateMachine. In each Region of the StateMachine or composite State owning the entryPoint, there is at most a single Transition from the entry point to a Vertex within that Region. 

**NOTE.** If the owning State has an associated entry Behavior, this Behavior is executed before any behavior associated with the outgoing Transition. If multiple Regions are involved, the entry point acts as a **fork** Pseudostate. 

- **exitPoint** – An **exitPoint** Pseudostate is an exit point of a StateMachine or composite State that provides encapsulation of the insides of the State or StateMachine. Transitions terminating on an exit point within any Region of the composite State or a StateMachine referenced by a submachine State implies exiting of this composite State or submachine State (with execution of its associated exit Behavior). If multiple Transitions from orthogonal Regions within the State terminate on this Pseudostate, then it acts like a **join** Pseudostate. 

- **terminate** – Entering a **terminate** Pseudostate implies that the execution of the StateMachine is terminated immediately. The StateMachine does not exit any States nor does it perform any exit Behaviors. Any executing doActivity Behaviors are automatically aborted. Entering a **terminate** Pseudostate is equivalent to invoking a DestroyObjectAction. 

**313** 

Unified Modeling Language 2.5.1

---

<!-- page 10 -->

#### **14.2.3.8 Transitions** 

A Transition is a single directed arc originating from a single source Vertex and terminating on a single target Vertex (the source and target may be the same Vertex), which specifies a valid fragment of a StateMachine Behavior. It may have an associated effect Behavior, which is executed when the Transition is traversed (executed). 

**NOTE.** The duration of a Transition traversal is undefined, allowing for different semantic interpretations, including both “zero” and non-“zero” time. 

Transitions are executed as part of a more complex _compound transition_ that takes a StateMachine execution from one stable state configuration to another. The semantics of compound transitions are described below. 

In the course of execution, a Transition instance is said to be: 

- _reached_ , when execution of its StateMachine execution has reached its source Vertex (i.e., its source State is in the active state configuration); 

- _traversed_ , when it is being executed (along with any associated effect Behavior); and 

- _completed_ , after it has reached its target Vertex. 

A Transition may own a set of Triggers, each of which specifies an Event whose occurrence, when dispatched, may trigger traversal of the Transition. A Transition trigger is said to be _enabled_ if the dispatched Event occurrence matches its Event type. When multiple triggers are defined for a Transition, they are logically disjunctive, that is, if _any_ of them are enabled, the Transition will be triggered. 

#### **14.2.3.8.1 Transition kinds relative to source** 

The semantics of a Transition depend on its relationship to its source Vertex. Three different possibilities are defined, depending on the value of the Transition’s kind attribute: 

- kind = **external** means that the Transition exits its source Vertex. If the Vertex is a State, then executing this Transition will result in the execution of any associated exit Behavior of that State. 

- kind = **local** is the opposite of external, meaning that the Transition does not exit its containing State (and, hence, the exit Behavior of the containing State will not be executed). However, for **local** Transitions the target Vertex must be different from its source Vertex. A **local** Transition can only exist within a composite State. 

- kind = **internal** is a special case of a **local** Transition that is a self-transition (i.e., with the same source and target States), such that the State is never exited (and, thus, not re-entered), which means that no exit or entry Behaviors are executed when this Transition is executed. This kind of Transition can only be defined if the source Vertex is a State. 

#### **14.2.3.8.2 High-level (group) Transitions** 

Transitions whose source Vertex is a composite States are called _high-level_ or _group_ Transitions. If they are **external** , group Transitions result in the exiting of all substates of the composite State, executing any defined exit Behaviors starting with the innermost States in the active state configuration. In case of **local** Transitions, the exit Behaviors of the source State and the entry Behaviors of the target State will be executed, but not those of the containing State. 

#### **14.2.3.8.3 Completion Transitions and completion events** 

A special kind of Transition is a completion Transition, which has an implicit trigger. The event that enables this trigger is called a _completion event_ and it signifies that all Behaviors associated with the source State of the completion Transition have completed execution. In case of simple States, a completion event is generated when the associated entry and doActivity Behaviors have completed executing. If no such Behaviors are defined, the completion event is generated upon entry into the State. For composite or submachine States, a completion event is generated under the following circumstances: 

- All internal activities (e.g., entry and doActivity Behaviors) have completed execution, and 

**314** 

Unified Modeling Language 2.5.1

---

<!-- page 11 -->

- if the State is a composite State, all its orthogonal Regions have reached a FinalState, or 

- if the State is a submachine State, the submachine StateMachine execution has reached a FinalState. 

Completion events have dispatching priority. That is, they are dispatched ahead of any pending Event occurrences in the event pool. If two or more completion events corresponding to multiple orthogonal Regions occur simultaneously (i.e., as a result of the same Event occurrence), the order in which such completion occurrences are processed is not defined. Completion of all top level Regions in a StateMachine corresponds to a completion of the Behavior of the StateMachine and results in its termination. 

#### _Transition guards_ 

A Transition may have an associated guard Constraint. Transitions that have a guard which evaluates to false are disabled. Guards are evaluated before the compound transition that contains them is enabled, _unless they are on Transitions that originate from a_ **choice** _Pseudostate_ . In the latter case, the guards are evaluated when the choice point is reached. A Transition that does not have an associated guard is treated as if it has a guard that is always **true** . 

**NOTE.** A completion Transition may also have a guard. 

A guard constraint may involve tests of orthogonal States of the current StateMachine, or explicitly designated States of some reachable object (for example, “in State1” or “not in State2”). State names may be fully qualified by the nested States and Regions that contain them, yielding pathnames of the form “RegionA::State1::Region1::State2::State3”. This may be used in case the same State name occurs in different composite State Regions. 

#### **14.2.3.8.4 Compound transitions** 

As noted earlier, when an Event occurrence triggers an enabled Transition or a StateMachine execution is created, this can initiate traversal of a set of connected and nested Transitions and Vertices until a stable state configuration is reached. In the general case, a trace of this traversal, known as a _compound transition_ , can be represented by an acyclical directed graph. The root (source) of this graph can be one of the following: 

- A Transition with one or more Triggers defined. 

- A completion Transition. 

- A set of Transitions (including, possibly, completion Transitions) originating from different orthogonal Regions that converge on a common **join** Pseudostate. 

- A Transition originating from an **initial** Pseudostate of the topmost Region (i.e., a Region owned by the StateMachine); this variant applies only to cases when the StateMachine instance is created. 

Branching in a compound transition execution occurs whenever an executing Transition performs a default entry into a State with multiple orthogonal Regions, with a separate branch created for each Region, or when a **fork** Pseudostate is encountered. The overall behavior that results from the execution of a compound transition is a partially ordered set of executions of Behaviors associated with the traversed elements, determined by the order in which the elements (Vertices and Transitions) are encountered. For example, if a Transition entering a compound State terminates on a substate of that State, then the effect Behavior of the Transition would be executed before the execution of the entry Behavior of the compound State, followed by the entry Behavior of the substate. If a **fork** Pseudostate is encountered in the traversal, then the effect Behaviors of the individual outgoing branches are, at least conceptually, executed concurrently with each other. 

If a **choice** or **join** point is reached with multiple outgoing Transitions with guards, a Transition whose guard evaluates to **true** will be taken. If more than one guard evaluates to **true** , one of these Transitions is chosen for continuing the traversal. The algorithm for making this selection is undefined. In case of Transitions originating from a **choice** Pseudostate, if no guards evaluate to **true** when the Pseudostate is reached, the model is ill formed. 

**315** 

Unified Modeling Language 2.5.1

---

<!-- page 12 -->

#### **14.2.3.8.5 Transition ownership** 

The owner of a Transition is not explicitly constrained, though the Region in which it is contained must be owned directly or indirectly by the owning StateMachine. A suggested owner of a Transition is the innermost Region that contains both its source and target Vertices. 

#### **14.2.3.9 Event Processing for StateMachines** 

#### **14.2.3.9.1 The run-to-completion paradigm** 

The processing of Event occurrences by a StateMachine execution conforms to the general semantics defined in Clause <u>13. Upon creation, a StateMachine will perform its initialization during which it executes an initial compound transition</u> prompted by the creation, after which it enters a _wait point_ . In case of StateMachine Behaviors, a wait point is represented by a stable state configuration. It remains thus until an Event stored in its event pool is dispatched. This Event is evaluated and, if it matches a valid Trigger of the StateMachine and there is at least one enabled Transition that can be triggered by that Event occurrence, a single StateMachine _step_ is executed. A step involves executing a compound transition and terminating on a stable state configuration (i.e., the next wait point). This cycle then repeats until either the StateMachine completes its Behavior or until it is asynchronously terminated by some external agent. 

StateMachines can respond to any of the Event types described in Clause 13 _as well as to completion events_ (see above). 

**NOTE.** As explained above, completion events have priority and will be dispatched ahead of any pending Event occurrences in the event pool. 

Event occurrences are detected, dispatched, and processed by the StateMachine execution, _one at a time_ . 

**NOTE.** The order of event dispatching is left undefined, allowing for varied scheduling algorithms. 

This cycle is referred to as the _run-to-completion paradigm_ , and the corresponding StateMachine step is called a _run-tocompletion step._ Run-to-completion means that, in the absence of exceptions or asynchronous destruction of the context Classifier object or the StateMachine execution, a pending Event occurrence is dispatched only _after the processing of the previous occurrence is completed_ and a stable state configuration has been reached. That is, an Event occurrence will never be dispatched while the StateMachine execution is busy processing the previous one. This behavioral paradigm was chosen to avoid complications arising from concurrency conflicts that may arise when a StateMachine tries to respond to multiple concurrent or overlapping events. 

When an Event occurrence is detected and dispatched, it may result in one or more Transitions being _enabled_ for firing. If no Transition is enabled and the corresponding Event type is not in any of the deferrableTriggers lists of the active state configuration, the dispatched Event occurrence is discarded and the run-to-completion step is completed trivially. 

Due to the presence of orthogonal Regions, it is possible that multiple Transitions (in different Regions) can be triggered by the same Event occurrence. The order in which these Transitions are executed is left undefined. Each orthogonal Region in the active state configuration that does not contain nested orthogonal Regions (i.e., a “bottomlevel” Region) can fire at most one Transition as a result of the current Event occurrence. When all orthogonal Regions have finished executing the Transition, the current Event occurrence is fully consumed, and the run-to-completion step is completed. 

As mentioned above, it is possible for multiple mutually exclusive Transitions in a given Region to be enabled for firing by the same Event occurrence. In those cases, only one is selected and executed. Which of the enabled Transitions is chosen is determined by the Transition selection algorithm described below. 

During a Transition, a number of actions Behaviors may be executed. If such a Behavior includes a synchronous invocation call on another object executing a StateMachine, then the Transition step is not completed until the invoked object method completes its run-to-completion step. 

Run-to-completion may be implemented in various ways. For active Classes, it may be realized by an event-loop running in its own thread, and that reads event occurrences from a pool. For passive Classes it may be implemented using a monitor. 

**316** 

Unified Modeling Language 2.5.1

---

<!-- page 13 -->

**IMPLEMENTATION NOTE** **_._** Run-to-completion is often mistakenly interpreted as implying that an executing StateMachine cannot be interrupted, which, of course would lead to priority inversion issues in some time-sensitive systems. However, this is not the case; in a given implementation a thread executing a StateMachine step can be suspended, allowing higher-priority threads to run, and, once it is allocated processor time again by the underlying thread scheduler, it can safely resume its execution and complete its event processing. 

#### **14.2.3.9.2 Enabled Transitions** 

A Transition is enabled if and only if: 

- All of its source States are in the active state configuration. 

- At least one of the triggers of the Transition has an Event that is matched by the Event type of the dispatched Event occurrence. In case of Signal Events, any occurrence of the same or compatible type as specified in the Trigger will match. If one of the Triggers is for an AnyReceiveEvent, then either a Signal or CallEvent satisfies this Trigger, provided that there is no other Signal or CallEvent Trigger for the same Transition or any other Transition having the same source Vertex as the Transition with the AnyReceiveEvent trigger (see also 13.3.1). 

- If there exists at least one full path from the source state configuration to either the target state configuration or to a dynamic **choice** Pseudostate in which all guard conditions are **true** (Transitions without guards are treated as if their guards are always **true** ). 

As more than one Transition may be enabled by the same Event occurrence, being enabled is a necessary but not sufficient condition for the firing of a Transition. 

#### **14.2.3.9.3 Conflicting Transitions** 

It is possible for more than one Transition to be enabled within a StateMachine. If that happens, then such Transitions may be _in conflict_ with each other. For example, consider the case of two Transitions originating from the same State, triggered by the same event, but with different guards. If that event occurs and both guard conditions are **true** , then at most one of those Transitions can fire in a given run-to-completion step. 

Two Transitions are said to conflict if they both exit the same State, or, more precisely, that the intersection of the set of States they exit is non-empty. Only Transitions that occur in mutually orthogonal Regions may be fired simultaneously. This constraint guarantees that the new active state configuration resulting from executing the set of Transitions is well formed. 

An **internal** Transition in a State conflicts only with Transitions that cause an exit from that State. 

#### **14.2.3.9.4 Firing priorities** 

In situations where there are conflicting Transitions, the selection of which Transitions will fire is based in part on an implicit priority. These priorities resolve some but not all Transition conflicts, as they only define a partial ordering. The priorities of conflicting Transitions are based on their relative position in the state hierarchy. By definition, a Transition originating from a substate has higher priority than a conflicting Transition originating from any of its containing States. 

The priority of a Transition is defined based on its source State. The priority of Transitions chained in a compound transition is based on the priority of the Transition with the most deeply nested source State. 

In general, if t1 is a Transition whose source State is s1, and t2 has source s2, then: 

- If s1 is a direct or indirectly nested substate of s2, then t1 has higher priority than t2. 

- If s1 and s2 are not in the same state configuration, then there is no priority difference between t1 and t2. 

#### **14.2.3.9.5 Transition selection algorithm** 

The set of Transitions that will fire are the Transitions in the Regions of the current state configuration that satisfy the following conditions: 

- All Transitions in the set are enabled. 

**317** 

Unified Modeling Language 2.5.1

---

<!-- page 14 -->

- There are no conflicting Transitions within the set. 

- There is no Transition outside the set that has higher priority than a Transition in the set (that is, enabled Transitions with highest priorities are in the set while conflicting Transitions with lower priorities are left out). 

This can be implemented by a greedy selection algorithm, with a straightforward traversal of the active state configuration. States in the active state configuration are traversed starting with the innermost nested simple States and working outwards. For each State at a given level, all originating Transitions are evaluated to determine if they are enabled. This traversal guarantees that the priority principle is not violated. The only non-trivial issue is resolving Transition conflicts across orthogonal States on all levels. This is resolved by terminating the search in each orthogonal State once a Transition inside any one of its components is fired. 

#### **14.2.3.9.6 Transition execution sequence** 

Every Transition, except for **internal** and **local** Transitions, causes exiting of a source State, and entering of the target State. These two States, which may be composite, are designated as the _main source_ and the _main target_ of a Transition respectively. 

The _main source_ is a direct substate of the Region that contains the source States, and the _main target_ is the substate of the Region that contains the target States. 

**NOTE.** A Transition from one Region to another in the same immediate enclosing composite State is not allowed. 

Once a Transition is enabled and is selected to fire, the following steps are carried out in order: 

- 1 Starting with the main source State, the States that contain the main source State are exited according to the rules of State exit (or, composite State exit if the main source State is nested) as described earlier. 

- 2 The series of State exits continues until the first Region that contains, directly or indirectly, both the main source and main target states is reached. The Region that contains both the main source and main target states is called their _least common ancestor_ . At that point, the effect Behavior of the Transition that connects the subconfiguration of source States to the sub-configuration of target States is executed. (A “sub-configuration” here refers to that subset of a full state configuration contained within the least common ancestor Region.) 

- 3 The configuration of States containing the main target State is entered, starting with the outermost State in the least common ancestor Region that contains the main target State. The execution of Behaviors follows the rules of State entry (or composite State entry) described earlier. 

This transition execution algorithm is illustrated by the StateMachine example in Figure 14.2. In this case, when event “sig” is dispatched while the StateMachine is in State “S11” (the main source), the following sequence of actions will be executed: 

xS11; t1; xS1; t2; eT1; eT11; t3; eT111 



<!-- Start of picture text -->
S<br>The Region of State S is<br>T1 the least common<br>ancestor of S11 and T111<br>entry/eT1<br>S1<br>exit/xS1 T11<br>entry/eT11<br>S11 sig/t1 /t2 /t3 T111<br>exit/xS11<br>entry/eT111<br><!-- End of picture text -->

**Figure 14.2  Compound transition example** 

**318** 

Unified Modeling Language 2.5.1

---

<!-- page 15 -->

### **14.2.4 Notation** 

#### **14.2.4.1 StateMachine Diagrams** 

StateMachine diagrams specify StateMachines. This Clause outlines the graphic elements that may be shown in StateMachine diagrams, and provides cross references where detailed information about the semantics and concrete notation for each element can be found. It also furnishes examples that illustrate how the graphic elements can be assembled into diagrams. 

A StateMachine diagram is a graph that represents a StateMachine. States and various other types of Vertices in the StateMachine graph are rendered by appropriate State and Pseudostate symbols, while Transitions are generally rendered by directed arcs that connect them, or by control symbols representing the actions of the Behavior on the Transition. 

#### **14.2.4.2 StateMachine** 

When depicting StateMachine redefinition in a class diagram, the default rectangle notation for Classifier can be used, with the keyword «statemachine» inside the name compartment above or before the name of the StateMachine. 

The association between a StateMachine and its context Classifier or BehavioralFeatures does not have a special graphical representation. 

#### **14.2.4.3 Region** 

A composite State or StateMachine with Regions is shown by tiling the graph Region of the State/StateMachine using dashed lines to divide it into Regions (Figure 14.3). Each Region may have an optional name and contains the nested disjoint States and the Transitions between these. The text compartments of the entire State are separated from the orthogonal Regions by a solid line. 

A composite State or StateMachine with just one Region is shown by showing a nested state diagram within the graph Region. 



**Figure 14.3  Notation for a composite State with Regions** 

#### **14.2.4.4 State** 

State is shown as a rectangle with rounded corners, with the State name shown within (Figure 14.4). 



**Figure 14.4  State notation** 

**319** 

Unified Modeling Language 2.5.1

---

<!-- page 16 -->

Optionally, it may have an attached name tab (Figure 14.5). The name tab is a rectangle, usually resting on the outside of the top side of a State and it contains the name of that State. It is normally used to keep the name of a composite State that has orthogonal Regions, but may be used in other cases as well. 



**Figure 14.5  State with a name tab** 

A State may be subdivided into multiple compartments separated from each other by a horizontal line (Figure 14.6). 

TypingPassword entry/setEchoInvisible() exit/setEchoNormal() character/handleCharacter() help/displayHelp() 

**Figure 14.6  State with compartments** 

The compartments of a State are: 

- name compartment 

- internal Behaviors compartment 

- internal Transitions compartment. 

A composite State also has a: 

- decomposition compartment. 

Each of these compartments is described below. 

- Name compartment 

This compartment holds the (optional) name of the State, as a string. States without names are anonymous and are all distinct. It is undesirable to show the same named State twice in the same diagram, as confusion may ensue, unless control icons are used to show a Transition-oriented view of the StateMachine. Name compartments should not be used if a name tab is used and vice versa. 

In case of a submachine State, the name of the referenced StateMachine is shown as a string following ‘:’ after the name of the State. 

- Internal activities Behaviors compartment 

This compartment holds a list of internal Behaviors associated with a State. Each entry has the following format: 

_<behavior-type-label> ['/' <behavior-expression>]_ 

The _<behavior-type-label>_ identifies the circumstances under which the Behavior specified by the _<behaviorexpression>_ will be invoked and can be one of the following: 

- **entry** — This label identifies a Behavior, specified by the corresponding expression, which is performed upon entry to the State (entry Behavior). 

**320** 

Unified Modeling Language 2.5.1

---

<!-- page 17 -->

- **exit** — This label identifies a Behavior, specified by the corresponding expression, that is performed upon exit from the State (exit Behavior). 

- **do** — This label identifies an ongoing Behavior (doActivity Behavior) that is performed as long as the modeled element is in the State or until the computation specified by the expression is completed. 

The optional _<behavior-expression>_ is an expression in some textual surface language, which may be either a vendor-specific or some standard language (see sub clause 16.1). 

- Internal Transition compartment 

This compartment contains a list of **internal** Transitions, where each item has the following syntax: 

_{<trigger>}* ['[' <guard>']'] [/<behavior-expression>]_ 

Where _<trigger>_ is the notation for Triggers (see sub clause 13.3.4), _<guard>_ is a Boolean expression for a guard, and the optional _<behavior-expression>_ is the specification of the effect Behavior to be executed if the Event occurrence matches the trigger and guard of the **internal** Transition. It is an expression written in some textual surface language, which may be either a vendor-specific or some standard language (see sub clause <u>16.1).</u> 

Alternatively, in place of a textual behavior expression, the various Behaviors associated with a State or **internal** Transition can be expressed using the appropriate graphical representation in a separate diagram (e.g., an activity diagram). 

#### **14.2.4.4.1 Composite State** 

- decomposition compartment 

This compartment shows its composition structure in terms of Regions, States, and Transition. In addition to the (optional) name and internal Transition compartments, the State may have an additional compartment that contains a nested diagram. For convenience and appearance, the text compartments may be shrunk horizontally within the graphic Region. 

In some cases, it is convenient to hide the decomposition of a composite State. For example, there may be a large number of States nested inside a composite State and they may simply not fit in the graphical space available for the diagram. In that case, the composite State may be represented by a simple State graphic with a special “composite” icon, usually in the lower right-hand corner (see Figure 14.8). This icon, consisting of two horizontally placed and connected States, is an optional visual cue that the State has a decomposition that is not shown in this particular diagram. Instead, the contents of the composite State are shown in a separate diagram. 

**NOTE.** The “hiding” here is purely a matter of graphical convenience and has no semantic significance in terms of access restrictions. 

A composite State may have one or more entry and exit points on its outside border or in close proximity of that border (inside or outside). 

**321** 

Unified Modeling Language 2.5.1

---

<!-- page 18 -->

**Figure 14.7  Composite State with two States** 



**Figure 14.8  Composite State with a hidden decomposition indicator icon** 



**Figure 14.9  Composite State with Regions** 

**322** 

Unified Modeling Language 2.5.1

---

<!-- page 19 -->

<!-- Start of picture text -->
LightOn<br>entry/ turn on main light<br>do/ flash secondary light<br>exit/ turn off main light; turn off secondary light<br>reset/<br>Initial Initial<br>go/<br>go/<br>Running Running Wait<br>stop/ stop/<br>pause/<br><!-- End of picture text -->

**Figure 14.10  Composite State with two Regions and entry, exit, and do Behaviors** 

#### **14.2.4.4.2 Submachine State** 

The submachine State is depicted as a normal State where the string in the name compartment has the following syntax: 

_<state-name> ‘:’ <name-of-referenced-StateMachine>_ 

The submachine State symbol may contain the references to one or more entry points and to one or more exit points. The notation for these connection point references comprises entry/exit Pseudostates on the border of the submachine State. The names are the names of the corresponding entry/exit points defined within the referenced StateMachine (see ConnectionPointReference). 

If the submachine StateMachine is entered through its default **initial** Pseudostate or if it is exited as a result of the completion of the submachine, it is not necessary to use the entry/exit point notation. Similarly, an exit point is not required if the exit occurs through an explicit group Transition that originates from the boundary of the submachine State (implying that it applies to all the substates of the submachine). 

Submachine States invoking the same submachine may occur multiple times in the same state diagram with the entry and exit points being part of different Transitions. 

The diagram in Figure 14.11 shows a fragment from a StateMachine diagram in which a submachine State (the FailureSubmachine) is referenced. The actual submachine StateMachine is defined in some enclosing or imported namespace. 

**323** 

Unified Modeling Language 2.5.1

---

<!-- page 20 -->

**Figure 14.11  Submachine State example** 

In the above example, the Transition triggered by Event “error1” will terminate on entry point “sub1” of the FailureSubmachine StateMachine. The “error3” Transition implies taking the default Transition of the FailureSubmachine. 

The Transition originating from the “subEnd” exit point of the submachine will execute the “fixed1” Behavior in addition to what is executed within the HandleFailure StateMachine. This Transition must have been triggered within the HandleFailure StateMachine. Finally, the Transition originating from the edge of the submachine State is taken as a result of the completion event generated when the FailureSubmachine reaches its FinalState. 

**NOTE.** The same notation would apply to composite States with the exception that there would be no reference to a StateMachine in the State name. 

Figure 14.12 is an example of a StateMachine defined with two exit points. Entry and exit points may be shown on the frame or within the state graph. Figure 14.12 is an example of a StateMachine defined with an exit point shown within the state graph. Figure 14.13 shows the same StateMachine using a notation shown on the frame of the StateMachine. 

**324** 

Unified Modeling Language 2.5.1

---

<!-- page 21 -->

**Figure 14.12  StateMachine with an exit point as part of the StateMachine graph** 



**Figure 14.13  StateMachine with an exit point on the border** 

In Figure 14.14 the StateMachine shown in Figure 14.13 is referenced in a submachine State, and the presentation option with the exit points on the State symbol is shown. 

**325** 

Unified Modeling Language 2.5.1

---

<!-- page 22 -->

**Figure 14.14  Submachine Sate that uses an exit point** 

An example of the notation for entry and exit points for composite States is shown in Figure 14.23. 

#### **14.2.4.4.3 State list notation** 

State lists provide a graphical shortcut for certain situations that sometimes occur in practice. 

**NOTE.** These are purely notational forms with no corresponding abstract syntax representation. They are interchanged with UML DI, see <u>Annex B.4.4.</u> 

Multiple effect-free Transitions with the same Trigger values originating on different States but all either (a) targeting a common **junction** Vertex with a single outgoing Transition or (b) terminating on the same target State, may be represented by a Single Transition-like arc originating from a State-like graphic element, labeled with a list of the names of the originating States. This arc terminates on the joint target State. Figure 14.15 shows both possibilities and Figure 14.16 shows the equivalent diagram without using statelists. 



**Figure 14.15  State list notation option** 

**326** 

Unified Modeling Language 2.5.1

---

<!-- page 23 -->

**Figure 14.16  Diagram equivalent to Figure 14.15 without using statelists** 

#### **14.2.4.5 FinalState** 

A FinalState is shown as a circle surrounding a small solid filled circle (see Figure 14.17). The corresponding completion Transition on the enclosing State has as notation an unlabeled Transition. 



**Figure 14.17  FinalState notation** 

Figure 14.7 has an example of a FinalState (the right-most of the States within the composite State). 

#### **14.2.4.6 Pseudostate** 

An **initial** Pseudostate is shown as a small solid filled circle (see Figure 14.18). In a Region of a ClassifierBehavior StateMachine, the Transition from an **initial** Pseudostate may be labeled with the Event type of the occurrence that creates the object; otherwise, it must be unlabeled. If it is unlabeled, it represents any Transition from the enclosing State. 



**Figure 14.18** initial **Pseudostate** 

A **shallowHistory** Pseudostate is indicated by a small circle containing an ‘H’ (see Figure 14.19). It applies to the State Region that directly encloses it. 



**Figure 14.19** shallowHistory **Pseudostate** 

A **deepHistory** Pseudostate is indicated by a small circle containing an ‘H*’ (see Figure 14.20). It applies to the State Region that directly encloses it. 



**Figure 14.20** deepHistory **Pseudostate** 

**327** 

Unified Modeling Language 2.5.1

---

<!-- page 24 -->

An entry point is shown as a small circle on the border of the StateMachine diagram or composite State, with the name associated with it (see Figure 14.21). 



#### **Figure 14.21** entryPoint **Pseudostate** 

Optionally it may be placed both within the StateMachine diagram and outside the border of the StateMachine diagram or composite State. 

An exit point is shown as a small circle with a cross on the border of the StateMachine diagram or composite State, with the name associated with it (see Figure 14.22). 



**Figure 14.22** exitPoint **Pseudostate** 

Optionally, an exit point symbol may be placed both within the StateMachine diagram or composite State and outside the border of the StateMachine diagram or composite State. Figure 14.23 illustrates the notation for depicting entry and exit points of composite States. 



**Figure 14.23  entryPoint and exitPoints on a composite State** 

Alternatively, the “bracket” notation shown in Figure 14.30 and Figure 14.31 can also be used for the transition-oriented notation. 

A **junction** is represented by a small filled circle (see Figure 14.24). 

**328** 

Unified Modeling Language 2.5.1

---

<!-- page 25 -->

**Figure 14.24** junction **Pseudostate with incoming and outgoing Transitions** 

A **choice** Pseudostate is shown as a diamond-shaped symbol as exemplified shown by the left-hand diagram in Figure 14.25. 



**Figure 14.25** choice **Pseudostates** 

**NOTE.** In cases when all guards associated with triggers of Transitions leaving a **choice** Pseudostate are binary expressions that share a common left operand, then the notation for **choice** Pseudostate may be simplified. The left operand may be placed inside the diamond-shaped symbol and the rest of the Guard expressions placed on the outgoing Transitions. This is illustrated by the right-hand diagram in Figure 14.25. 

A **terminate** Pseudostate is shown as a cross, see Figure 14.26. 



**Figure 14.26** terminate **Pseudostate** 

The notation for a **fork** and **join** is a short heavy bar (Figure 14.27). The bar may have one or more arrows from source States to the bar (when representing a join). The bar may have one or more arrows from the bar to States (when representing a fork). A Transition string may be shown near the bar. 

**329** 

Unified Modeling Language 2.5.1

---

<!-- page 26 -->

**Figure 14.27** fork **and** join **Pseudostates** 

#### **14.2.4.7 ConnectionPointReference** 

A connection point reference to an entry point has the same notation as an entry Pseudostate. The circle is placed on the border of the State symbol of a submachine State. 



**Figure 14.28  Entry point ConnectionPointReference notation** 

A connection point reference to an exit point has the same notation as an exit Pseudostate. The encircled cross is placed on the border of the State symbol of a submachine State. 



**Figure 14.29  Exit point ConnectionPointReference notation** 

Alternatively, a connection point reference to an entry point can also be visualized using a “bracketed space” symbol as shown in Figure 14.30. The text inside the symbol shall contain ‘via’ followed by the name of the connection point. This notation may only be used if the Transition ending with the connection point is defined using the graphical Transition notation, such as the one shown in Figure 14.32. 

**330** 

Unified Modeling Language 2.5.1

---

<!-- page 27 -->

**Figure 14.30  Alternative entry point ConnectionPointReference notation** 

A connection point reference to an exit point can also be visualized using a “bracketed space” symbol as shown in Figure 14.31. The text inside the symbol shall contain ‘via’ followed by the name of the connection point. This notation may only be used if the Transition associated with the connection point is defined using the graphical Transition notation such as the one shown in Figure 14.32. 



**Figure 14.31  Alternative exit point ConnectionPointReference notation** 

#### **14.2.4.8 Transition** 

The default _textual_ notation for a Transition is defined by the following BNF expression: 

_[<trigger> [‘,’ <trigger>]* [‘[‘ <guard>’]’] [‘/’ <behavior-expression>]]_ 

Where _<trigger>_ is the standard notation for Triggers (see sub clause 13.3.4), _<guard>_ is a Boolean expression for a guard, and the optional _<behavior-expression>_ is an expression specifying the effect Behavior written in some vendorspecific or standard textual surface language (see sub clause 16.1). The trigger may be any of the standard trigger types. SignalEvent triggers and CallEvent triggers are not distinguishable by syntax and must be discriminated by their declaration elsewhere. 

As an alternative, in cases where the effect Behavior can be described as a control-flow based sequence of Actions, there is a graphical representation for Transitions and compound transitions which is similar to the notation used for Activities. 

**NOTE** . Although this alternative notation contains graphical elements reminiscent of the notation used for Activities, it is a distinct form applicable only to StateMachines, and its elements map to appropriate StateMachine concepts. 

This notation is in the form of a directed graph, which consists of one or more graphical symbols interconnected by directed arcs that represent control flow (see Figure 14.32). In all cases except for the Transition originating from the **initial** Pseudostate, the starting symbol, which has the form of the standard simple State notation, represents the source State of the Transition. If this Transition has a Signal-based Trigger, then the source state symbol is connected by an arc 

**331** 

Unified Modeling Language 2.5.1

---

<!-- page 28 -->

pointing to a special _Signal receipt_ symbol described below. If there are multiple Triggers for the Transition, they are all listed in the same symbol as explained below. 

If the Transition originates from the **initial** Pseudostate, the starting symbol is the _initial symbol_ , which is the same as used for the **initial** Pseudostate: a filled black circle. In that case, there is no Signal receipt symbol immediately following the starting symbol. 

Except for end symbols that terminate the paths, any of the following symbols can appear in the chain as appropriate: 

- an action symbol 

- a choice point symbol 

- a Signal send symbol 

- a merge symbol 

The terminating symbol in these directed graphs is always either a State-like symbol representing the target State of the transition or a final state symbol (which is the same as the symbol for a FinalState). 

#### **14.2.4.8.1 Action symbols** 

Each action symbol is represented by a rectangle with an optional textual specification of the action. It maps either to an OpaqueAction or to a SequenceNode containing one or more Actions executed in sequence (see sub clause <u>16.11.3) and</u> which are part of the Activity specifying the effect Behavior of the appropriate Transition in the compound transition. 

#### **14.2.4.8.2 Signal receipt symbol** 

The Signal receipt symbol is shown as a five-pointed polygon that looks like a rectangle with a triangular notch in one of its sides (either one). It maps to the trigger of the Transition and does _not_ map to an Action of the Activity that specifies the effect Behavior. The names of the Signals of the Trigger as well as any guard are contained within the symbol as follows: 

_<trigger> [‘,’ <trigger>]* [‘[‘ <guard> ‘]’]_ 

Where _<trigger>_ is specified as described in sub clause 13.3.4 with the restriction that only Signal and change Event types are allowed. The trigger symbol is always first in the path of symbols and a compound transition can only have at most one such symbol. 

#### **14.2.4.8.3 Signal send symbol** 

This represents the special action of sending a signal and maps directly to a SendSignalAction that is part of the Activity that describes the effect Behavior of the corresponding Transition. The notation corresponds to the notation for the SendSignalAction (see sub clause 16.3.4). 

#### **14.2.4.8.4 Choice point symbol** 

This symbol maps directly to a **choice** Pseudostate and uses the same notation. 

**NOTE.** It is not part of any Activity. 

#### **14.2.4.8.5 Merge symbol** 

A merge symbol is used to join multiple control-flow arcs and maps directly to a **junction** Pseudostate and uses the same notation. It is not part of any Activity. 

Figure 14.32 shows a compound transition consisting of four connected Transitions: one from the Idle State to the choice symbol, one for each of the branches of the choice through the junction symbol, and one from the **junction** Pseudostate to the Busy State. 

**332** 

Unified Modeling Language 2.5.1

---

<!-- page 29 -->

**Figure 14.32  Symbols for Signal reception, Sending, and Actions on a Transition** 

#### **14.2.4.8.6 Deferred triggers** 

A deferrable trigger is shown by listing it within the State followed by a slash and the label “ **defer** ”. An example of this notation is shown in Figure 14.33. In this example, handling of the “request” event occurrence is deferred in States “Initializing” and “Primed”. However, it will be handled once the “Operational” State is reached. 

**333** 

Unified Modeling Language 2.5.1

---

<!-- page 30 -->

<!-- Start of picture text -->
Initializing<br>request/defer<br>initDone/<br>Primed<br>request/defer<br>start/<br>Operational<br>request/handleReq()<br><!-- End of picture text -->

**Figure 14.33  Deferred Trigger notation** 

#### **14.2.4.9 TransitionKind** 

- Transitions of the kind **internal** are not shown explicitly in diagrams. 

- Transitions of the kind **local** can originate from the border of the containing composite State, or one of its entry points, or from a Vertex within the composite State. (Alternatively, a Transition of kind **local** can be shown as a Transition leaving a State symbol containing the text “*.” The Transition is then considered to belong to the enclosing composite State.) Transitions of this kind can only terminate on the border of the composite State, or one of its exit points, or on a Vertex within the composite State. All of the Transitions in Figure 14.34 are **local** . 

- Transitions of kind **external** can target any Vertex contained within or external to the source Vertex. The part of the **external** Transition closest to the source must be drawn outside of the source Vertex border. In the case of an **external** self Transition where the source is a State or exit point on the State, it may target the State itself or an entry point on the State and it will be drawn completely outside of the State border. All of the Transitions in Figure 14.35 are **external** . 

**334** 

Unified Modeling Language 2.5.1

---

<!-- page 31 -->

**Figure 14.34  Local Transitions** 



**Figure 14.35  External Transitions** 

### **14.2.5 Examples** 

**Figure 14.36** is an example StateMachine diagram for the StateMachine for simple telephone. In addition to an **initial** Pseudostate, the StateMachine has an entry point called “activeEntry”. Also, in addition to the FinalState, it has an exit point called “aborted.” 

**335** 

Unified Modeling Language 2.5.1

---

<!-- page 32 -->

**Figure 14.36  StateMachine diagram representing a telephone** 

An example of submachine usage is shown in Figure 14.12 and Figure 14.13. 

## **14.3 StateMachine Redefinition** 

### **14.3.1 Summary** 

StateMachines are used for the definition of Behavior (for example, Classes that are generalizable). As part of the specialization of a Class it may be required to specialize its Behavior definitions. This is achieved by defining the Behavior of the specialized Classifier as an extension of the Behavior of the general Classifier using redefinition. 

**336** 

Unified Modeling Language 2.5.1

---

<!-- page 33 -->

### **14.3.2 Abstract Syntax** 



**Figure 14.37  StateMachine redefinition** 

### **14.3.3 Semantics** 

#### **14.3.3.1 StateMachine Extension** 

A StateMachine can redefine one or more other StateMachines, in which case it is an _extension_ of the redefined StateMachines. A region of an extension StateMachine can redefine one or more regions of its extendedStateMachines. The baseline behavior of the extension StateMachine is as if it contained the union of the regions of the extension StateMachine and of all non-redefined regions of all its extendedStateMachines. An extension StateMachine may also add new connectionPoint Pseudostates or redefine connectionPoints from any of its extendedStateMachines. 

If a StateMachine has a context BehavioredClassifier (see sub clause 13.2.3.4), then this BehavioredClassifier is also its redefinitionContext (see sub clause 9.2.3.3). This includes the cases of a StateMachine that is a classifierBehavior of the general BehavioredClassifer or a StateMachine used to specify a method of a BehavioralFeature of the general BehavioredClassifier. When the context BehavioredClassifier is specialized, an associated StateMachine can then be extended by a corresponding StateMachine in the context of the specialized BehavioredClassifier. 

#### **14.3.3.2 Region Redefinition** 

A Region that is a region of an extension StateMachine can redefine a Region that is a region of an extendedStateMachine of that StateMachine. A Region that is a region of a redefining State in an extension StateMachine (see sub clause 14.3.3.3) can redefine a Region that is a region of the redefined State in an extendedStateMachine of that StateMachine. In either case, the redefining Region is called an extension of the redefined Region. The baseline behavior of the extension Region is as if it contained the union of the Vertices and Transitions contained in the extension Region and of all the non-redefined Vertices and Transitions contained in its extended Region. 

**337** 

Unified Modeling Language 2.5.1

---

<!-- page 34 -->

#### **14.3.3.3 Vertex Redefinition** 

A Vertex defined in an extension Region can redefine a Vertex of the same kind in the extended Region of the extension Region. 

A State can only be redefined by a State. If a redefining State specifies an entry, exit and/or doActivity Behavior, then that is what applies for the redefining State, regardless of whether the redefined State specifies a similar such Behavior. However, if the redefining State does not specify an entry, exit and/or doActivity Behavior, but there is a corresponding Behavior applicable to the redefined State, then the redefined State Behavior also applies to the redefining State. Any deferrableTriggers applicable to the redefined State also apply to the redefining State, and the redefining state can also add new deferrableTriggers. 

If the redefined State is not a submachine State, then the redefining State can also 

- Redefine Regions of the redefined State (if it is a composite State), 

- Add Regions to the redefined State, 

- Redefine connectionPoint Pseudostates of the redefined State (if it is a composite State), 

- Add connectionPoint Pseudostates to the redefined State. 

A submachine State can only be redefined by a submachine State whose submachine is an extension of the submachine of the redefined State. The redefining State can: 

- Redefine connection ConnectionPointReferences of the redefined State, 

- Add connection ConnectionPointReferences to the redefined State. 

A FinalState can only be redefined by a FinalState. 

A Pseudostate can only be redefined by a Pseudostate of the same kind. If the redefined Pseudostate is owned as a connectionPoint of a State, then the redefining Pseudostate must be a connectionPoint of a redefinition of the owning State of its redefined Pseudostate. 

A ConnectionPointReference can only be redefined by a ConnectionPointReference whose state is a redefinition of the state of the redefined ConnectionPointReference. 

#### **14.3.3.4 Transition Redefinition** 

A Transition defined in an extension Region can redefine a Transition defined in the extended Region of the extension Region. The source Vertex of the redefining Transition must be a redefinition of the source Vertex of the redefined Transition. The target Vertex of the redefining Transition can be either a redefinition of the target Vertex of the redefined Transition or an added Vertex. Any triggers applicable to the redefined Transition also apply to the redefining Transition, and the redefining Transition can add new triggers. If a redefining Transition specifies a guard Constraint and/or effect Behavior, then that is what applies to the redefining Transition. However, if the redefining Transition does not specify a guard Constraint and/or effect behavior, but there is a guard Constraint and/or effect Behavior that applies to the redefined Transition, then the guard and/or effect from the redefined Transition also applies to the redefining Transition. 

### **14.3.4 Notation** 

An extension StateMachine is shown with the keyword «extended» after the name of the StateMachine on a diagram for it (e.g., see Figure 14.39 and Figure 14.40). Similarly, the keyword «extended» can optionally be added after the name of an extension Region or a redefining Vertex or Transition. Redefining Vertices and Transitions are drawn with either dashed lines or light-toned lines (e.g., see Figure 14.39). Vertices and Transitions from an extendedStateMachine that are _not_ redefined in an extension StateMachine may also be shown on a diagram of the extension StateMachine drawn with either dashed or light- toned lines. Finally, if a Region, Vertex or Transition has isLeaf = true, the keyword «final» may optionally be added following the name of the element. 

**338** 

Unified Modeling Language 2.5.1

---

<!-- page 35 -->

### **14.3.5 Examples** 

As an example of StateMachine extension, the States VerifyCard and OutOfService in the ATM StateMachine in Figure 14.38 have been designated as final, which means that they cannot be redefined in extensions of ATM. All other States can be redefined. The VerifyTransaction to ReleaseCard Transition has also been specified as final, so it also cannot be redefined in extensions of ATM. 



**Figure 14.38  A general StateMachine** 

In Figure 14.39, an extended ATM is defined that redefines the composite State ReadAmount to add the State EnterAmount, so that users can enter a desired amount, along with two new Transitions, one into and one out of the new State. The State SelectedAmount and the FinalState from ReadAmount are redefined in order to act as the source or target for a new Transition. In addition, the State VerifyTransaction is redefined in order to act as the source of a new Transition with the new State EnterAmount as its target. 

**339** 

Unified Modeling Language 2.5.1

---

<!-- page 36 -->

**Figure 14.39  An extended StateMachine** 

Figure 14.40 shows an example of further extending the StateMachine shown in Figure 14.39 by adding Transitions. 



**Figure 14.40  Adding Transitions** 

## **14.4 ProtocolStateMachines** 

### **14.4.1 Summary** 

ProtocolStateMachines are used to express usage protocols. ProtocolStateMachines express the legal sequences of Event occurrences to which the Behaviors of an associated BehavioredClassifier must conform. The StateMachine 

**340** 

Unified Modeling Language 2.5.1

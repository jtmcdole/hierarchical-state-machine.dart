part of '../machine.dart';

/// Given two states, return their lowest common ancestor (LCA) defined as
/// the super state of both source and target.
///
/// Example:
///     left: [A, B, C, D, E, F]
///     right: [A, B, C, G, H, I]
///     LCA: C
///
///     left: [A, B, C]
///     right: [A, B]
///     LCA: A
BaseState<S, E>? lowestCommonAncestor<S, E>(
  BaseState<S, E> left,
  BaseState<S, E> right,
) {
  var iLeft = left.path.iterator;
  var iRight = right.path.iterator;
  BaseState<S, E>? common;
  while (iLeft.moveNext() && iRight.moveNext()) {
    if (iLeft.current != iRight.current) break;
    common = iLeft.current;
  }

  // Make sure to return the ancestor of both.
  if (common == left || common == right) {
    common = common?.parent;
  }

  return common;
}

/// Provides a helper method to find the LCA of a collection of states.
extension StateLCAExtension<S, E> on List<BaseState<S, E>> {
  /// Finds the Lowest Common Ancestor for a collection of states.
  ///
  /// Returns null if the collection is empty.
  BaseState<S, E>? lca() {
    if (isEmpty) return null;
    if (length == 1) return first.parent;

    // Convert to lists once to allow indexed access.
    final paths = [for (final state in this) state.path];
    final common = _commonPrefix(paths);

    // Strict Ancestor Rule: If the common node is one of the target states,
    // the true common ancestor must be its parent.
    for (final state in this) {
      if (identical(state, common)) {
        return common?.parent;
      }
    }

    return common;
  }

  BaseState<S, E>? _commonPrefix(List<List<BaseState<S, E>>> paths) {
    // The shortest path defines the maximum possible depth of the LCA.
    var minLength = paths.first.length;
    for (var i = 1; i < paths.length; i++) {
      if (paths[i].length < minLength) {
        minLength = paths[i].length;
      }
    }

    BaseState<S, E>? common;
    for (var i = 0; i < minLength; i++) {
      final candidate = paths.first[i];
      for (var j = 1; j < paths.length; j++) {
        if (paths[j][i] != candidate) return common;
      }
      common = candidate;
    }

    return common;
  }
}

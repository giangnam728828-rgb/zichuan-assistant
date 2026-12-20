// Which pointers went down on the pet's own body, so the page's outer swipe
// recognisers (the drawer and the quick panel) can leave those alone.
//
// The pet's Pan and the shell's [DrawerDragRecognizer] / [QuickPanelDragRecognizer]
// meet in one gesture arena. The shell's recognisers decide at 8 px; the pet's
// pan waits for the pan slop, so on a plain sideways drag the shell wins and the
// pet cannot be moved at all.
//
// A pointer that starts on the pet's body belongs to the pet. The body is
// deeper in the hit-test path than the shell's detector, so its `Listener` sees
// the down event first; the shell's recognisers then read the claim in
// `addPointer` and stay out of the arena for that pointer altogether. Anything
// else — the canvas around the body, the transparent corners, the bubble, the
// buttons beside it — is not claimed, and the shell behaves as it always did.
//
// The claim lives exactly as long as the pointer: released on up and on cancel,
// and dropped wholesale when the stage that made it goes away.

import 'package:flutter/foundation.dart';

/// Pointers the pet's body is holding. Process-wide, like the arena it feeds.
class PetPointerClaims {
  PetPointerClaims._();

  static final PetPointerClaims instance = PetPointerClaims._();

  final Set<int> _claimed = <int>{};

  /// Whether [pointer] went down on the pet's body and is still down.
  bool claims(int pointer) => _claimed.contains(pointer);

  /// The body takes [pointer]; the shell's recognisers must not compete for it.
  void claim(int pointer) => _claimed.add(pointer);

  /// [pointer] is up or was cancelled: the shell may have it again.
  void release(int pointer) => _claimed.remove(pointer);

  /// Every claim is gone (the stage that made them left the tree).
  void clear() => _claimed.clear();

  @visibleForTesting
  Set<int> get claimed => Set.unmodifiable(_claimed);
}

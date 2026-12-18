import 'dart:async';
import 'dart:io';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_storage/firebase_storage.dart';
import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:provider/provider.dart';

import '../../core/services/visual_moderation_service.dart';
import '../../widgets/looping_video.dart';
import 'selfie_card.dart';
import '../../widgets/neon_dialog.dart';
import '../../core/friendly_error.dart';

/// The MANDATORY 60-second "tell me about yourself" intro video (User
/// Profile System). This is the opponent's ammo, studied on a loop during
/// the pre-match reveal, and it is required before a player can battle
/// (enforced server-side in enterQueue - this card is how they satisfy it).
///
/// Chosen over a live pre-match video chat for cost and safety: a stored
/// file joins no Agora channel (no per-minute billing) and is screened
/// frame by frame at upload, before anyone sees it, rather than a live
/// stranger feed sampled every few seconds.
class IntroVideoCard extends StatefulWidget {
  const IntroVideoCard({super.key, this.active = true, this.bare = false});

  /// Inside the ranked setup flow the screen already has its own title and
  /// explanation, so the card's heading and text are left off (they said the
  /// same thing twice).
  final bool bare;

  /// False while the Profile tab is hidden behind another tab. See
  /// [LoopingVideo.active].
  final bool active;

  @override
  State<IntroVideoCard> createState() => _IntroVideoCardState();
}

class _IntroVideoCardState extends State<IntroVideoCard> {
  String? _videoUrl;
  bool _loading = true;
  bool _busy = false;
  String? _status;
  StreamSubscription<DocumentSnapshot<Map<String, dynamic>>>? _sub;

  DocumentReference<Map<String, dynamic>> get _userRef => FirebaseFirestore
      .instance
      .collection('users')
      .doc(FirebaseAuth.instance.currentUser!.uid);

  @override
  void initState() {
    super.initState();
    // LIVE, not a one-time read: the card is mounted inside the profile tab,
    // which is built once in the background (IndexedStack), so a one-shot load
    // in initState would cache "no video" if it ran before the upload saved -
    // and the video would look lost even though it is safely in Firestore.
    // Watching the doc means the card always reflects what is actually saved,
    // immediately after recording and whenever the profile is reopened.
    _sub = _userRef.snapshots().listen(
      (snap) {
        if (!mounted) return;
        final profile = snap.data()?['profile'] as Map<String, dynamic>? ?? {};
        setState(() {
          _videoUrl = profile['introVideoUrl'] as String?;
          _loading = false;
        });
      },
      onError: (_) {
        if (mounted) setState(() => _loading = false);
      },
    );
  }

  @override
  void dispose() {
    _sub?.cancel();
    super.dispose();
  }

  Future<void> _record() async {
    // Read the service before the async gap, in case this State is disposed
    // while the camera is open.
    final moderation = context.read<VisualModerationService>();
    final picker = ImagePicker();
    final XFile? picked;
    try {
      picked = await picker.pickVideo(
        source: ImageSource.camera,
        // Open the front (selfie) camera by default - the intro is you talking
        // to camera, same as a battle. Without this the OS opens the rear
        // camera and everyone starts by flipping it round. A best-effort hint:
        // some OEM camera apps ignore it, but it costs nothing where honoured.
        preferredCameraDevice: CameraDevice.front,
        maxDuration: const Duration(seconds: 60),
      );
    } catch (_) {
      // Camera permission denied: pickVideo throws instead of returning null,
      // so without this the button silently did nothing.
      if (mounted) setState(() => _status = kCameraOffMessage);
      return;
    }
    if (picked == null || !mounted) return;

    setState(() {
      _busy = true;
      _status = null;
    });

    bool saved = false;
    final uid = FirebaseAuth.instance.currentUser!.uid;
    final path =
        'profile_videos/$uid/intro_${DateTime.now().millisecondsSinceEpoch}.mp4';
    final ref = FirebaseStorage.instance.ref(path);

    try {
      await ref.putFile(
        File(picked.path),
        SettableMetadata(contentType: 'video/mp4'),
      );

      // Screened at upload: the URL is only written after approval, so its
      // presence IS the approved flag the battle gate reads.
      final rejection = await moderation.checkVideo(path);
      if (rejection != null) {
        await ref.delete();
        if (mounted) setState(() => _status = 'Video rejected: $rejection');
        return;
      }

      final url = await ref.getDownloadURL();
      final oldUrl = _videoUrl;
      await _userRef.set({
        'profile': {'introVideoUrl': url},
      }, SetOptions(merge: true));

      // Best-effort cleanup of the previous file so old intros do not pile
      // up in Storage. Never fatal - the profile field is the source of
      // truth for what actually plays.
      if (oldUrl != null && oldUrl.isNotEmpty) {
        try {
          await FirebaseStorage.instance.refFromURL(oldUrl).delete();
        } catch (_) {}
      }

      saved = true;
      if (mounted) {
        setState(() {
          _videoUrl = url;
          _status = 'Intro saved.';
        });
      }
    } catch (e) {
      if (mounted) {
        setState(
          () => _status = friendlyError(
            e,
            fallback: "Couldn't save your intro. Try again.",
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }

    // ONE-STEP FEEL: the moment the intro is saved, nudge straight into the
    // quick selfie if they don't have one yet - so the two required steps feel
    // like one flow, not two things to hunt for.
    if (saved && mounted) await _promptSelfieIfNeeded();
  }

  Future<void> _promptSelfieIfNeeded() async {
    String? face;
    try {
      final snap = await _userRef.get();
      face =
          (snap.data()?['profile'] as Map<String, dynamic>?)?['facePhotoUrl']
              as String?;
    } catch (_) {
      return;
    }
    if ((face != null && face.isNotEmpty) || !mounted) return;

    final go = await showDialog<bool>(
      context: context,
      builder: (ctx) => NeonDialog(
        title: const Text('One more quick thing'),
        content: const Text(
          'Intro saved. Now a quick selfie so your opponent can see who '
          'they\'re facing — takes a few seconds.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Later'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Take selfie'),
          ),
        ],
      ),
    );
    if (go != true || !mounted) return;

    setState(() {
      _busy = true;
      _status = null;
    });
    final result = await SelfieCard.capture(context);
    if (!mounted) return;
    setState(() {
      _busy = false;
      if (result.ok) {
        _status = 'Intro + selfie saved. You\'re ready to battle.';
      } else if (!result.cancelled) {
        _status = result.reason;
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final scheme = Theme.of(context).colorScheme;
    final hasVideo = _videoUrl != null && _videoUrl!.isNotEmpty;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (!widget.bare) ...[
          Row(
            children: [
              Text('Intro video', style: text.titleMedium),
              const SizedBox(width: 8),
              if (!hasVideo)
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 2,
                  ),
                  decoration: BoxDecoration(
                    color: scheme.primary.withValues(alpha: 0.15),
                    borderRadius: BorderRadius.circular(6),
                  ),
                  child: Text(
                    'Required',
                    style: text.labelSmall?.copyWith(color: scheme.primary),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 4),
          Text(
            hasVideo
                ? 'Your 60-second "tell me about yourself". Opponents watch it '
                      'before your battle to find their angle. It is saved - you '
                      'can leave and come back.'
                : 'Tell us about yourself in 60 seconds. Be serious and honest - '
                      'it makes the battle more entertaining and fun to watch.',
            style: text.bodySmall,
          ),
          const SizedBox(height: 12),
        ],
        if (_loading)
          const Center(child: CircularProgressIndicator())
        else if (hasVideo)
          Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              ConstrainedBox(
                constraints: const BoxConstraints(maxHeight: 320),
                child: Align(
                  // Your OWN intro: tap to play rather than looping at you every
                  // time you open Profile (you have seen it). Sound on, since
                  // pressing play means you want to hear it. Also paused while
                  // the Profile tab is hidden, since the tab stays loaded.
                  child: LoopingVideo(
                    url: _videoUrl!,
                    autoPlay: false,
                    active: widget.active,
                  ),
                ),
              ),
              const SizedBox(height: 8),
              OutlinedButton.icon(
                onPressed: _busy ? null : _record,
                icon: const Icon(Icons.videocam_outlined, size: 18),
                label: const Text('Re-record'),
              ),
            ],
          )
        else
          FilledButton.icon(
            onPressed: _busy ? null : _record,
            icon: const Icon(Icons.videocam, size: 18),
            label: const Text('Record intro (60s)'),
          ),
        if (_busy)
          const Padding(
            padding: EdgeInsets.only(top: 12),
            child: Row(
              children: [
                SizedBox(
                  width: 16,
                  height: 16,
                  child: CircularProgressIndicator(strokeWidth: 2),
                ),
                SizedBox(width: 12),
                Expanded(child: Text('Checking your video...')),
              ],
            ),
          ),
        if (_status != null)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Text(_status!, style: text.bodySmall),
          ),
      ],
    );
  }
}

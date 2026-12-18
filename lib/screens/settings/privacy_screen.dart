import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:cloud_functions/cloud_functions.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/contact_hash.dart';
import '../../core/services/auth_service.dart';
import '../../core/friendly_error.dart';

/// Privacy controls (2026-11-19). Whether people who already have your
/// number can find you through "Friends from contacts" (on by default,
/// absent = on; `contactDiscoverable: false` hides you from every contact
/// lookup - functions/contactMatch.js `visibleMatch`), and - for older
/// accounts made before sign-up required a phone - adding a verified number
/// (2026-12-06), which is what makes an account findable at all.
class PrivacyScreen extends StatelessWidget {
  const PrivacyScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final uid = FirebaseAuth.instance.currentUser?.uid;
    final text = Theme.of(context).textTheme;
    if (uid == null) return const Scaffold();
    final ref = FirebaseFirestore.instance.collection('users').doc(uid);
    return Scaffold(
      appBar: AppBar(title: const Text('Privacy')),
      body: StreamBuilder<DocumentSnapshot<Map<String, dynamic>>>(
        stream: ref.snapshots(),
        builder: (context, snap) {
          final on = snap.data?.data()?['contactDiscoverable'] != false;
          // Absent = listed (functions/playerDirectory.js). Moved here from
          // Profile 2026-12-17 so both "who can find me" controls sit together.
          final listed = snap.data?.data()?['directoryListed'] != false;
          return ListView(
            padding: const EdgeInsets.symmetric(vertical: 8),
            children: [
              const _PhoneSection(),
              const Divider(height: 24),
              SwitchListTile(
                value: on,
                onChanged: (v) => ref.set({
                  'contactDiscoverable': v,
                }, SetOptions(merge: true)),
                title: const Text('Let people who have my number find me'),
                subtitle: const Text(
                  'Friends who already have your number in their contacts '
                  'can see you are on The Bully League and challenge you.',
                ),
              ),
              SwitchListTile(
                value: listed,
                onChanged: (v) => ref.set({
                  'directoryListed': v,
                }, SetOptions(merge: true)),
                title: const Text('Let people find me by name'),
                subtitle: const Text(
                  'Subscribers can search for your username and see your '
                  'photo and rank. Turn this off and you stop appearing in '
                  'search entirely.',
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
                child: Text(
                  'Your phone number is never shown to anyone.',
                  style: text.bodySmall,
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}

enum _PhoneStep { idle, enterNumber, enterCode, busy }

/// Shows the linked number, or lets an older account add one (SMS code,
/// then linked to this account).
class _PhoneSection extends StatefulWidget {
  const _PhoneSection();

  @override
  State<_PhoneSection> createState() => _PhoneSectionState();
}

class _PhoneSectionState extends State<_PhoneSection> {
  _PhoneStep _step = _PhoneStep.idle;
  final _number = TextEditingController();
  final _code = TextEditingController();
  String? _error;

  @override
  void dispose() {
    _number.dispose();
    _code.dispose();
    super.dispose();
  }

  String _friendly(Object e) {
    if (e is FirebaseAuthException) {
      switch (e.code) {
        case 'credential-already-in-use':
        case 'account-exists-with-different-credential':
          return 'That number is already on another account.';
        case 'provider-already-linked':
          return 'This account already has a phone number.';
        case 'invalid-verification-code':
          return "That code didn't work. Check it and try again.";
        case 'session-expired':
        case 'code-expired':
          return 'That code expired. Send a new one.';
        case 'too-many-requests':
          return 'Too many tries. Wait a bit and try again.';
      }
      return friendlyError(e, fallback: 'Something went wrong. Try again.');
    }
    return 'Something went wrong.';
  }

  Future<void> _sendCode() async {
    final e164 = normalizeE164(_number.text);
    if (e164 == null) {
      setState(() => _error = 'Enter a full number, like (619) 555-0123.');
      return;
    }
    setState(() {
      _error = null;
      _step = _PhoneStep.busy;
    });
    final auth = context.read<AuthService>();
    await auth.sendPhoneCode(
      phoneE164: e164,
      onCodeSent: () {
        if (mounted) setState(() => _step = _PhoneStep.enterCode);
      },
      onAutoResolved: () => _link(null),
      onError: (m) {
        if (mounted) {
          setState(() {
            _error = m;
            _step = _PhoneStep.enterNumber;
          });
        }
      },
    );
  }

  Future<void> _link(String? code) async {
    setState(() {
      _error = null;
      _step = _PhoneStep.busy;
    });
    try {
      await context.read<AuthService>().linkPhoneToCurrentUser(smsCode: code);
      // File it privately + index it for "friends from contacts".
      try {
        await FirebaseFunctions.instance
            .httpsCallable('finalizePhoneSignup')
            .call<Map<String, dynamic>>();
      } catch (_) {
        // Best-effort; the app re-files it on the next launch anyway.
      }
      if (!mounted) return;
      setState(() => _step = _PhoneStep.idle);
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('Phone number added.')));
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = _friendly(e);
        _step = code == null ? _PhoneStep.enterNumber : _PhoneStep.enterCode;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final phone = FirebaseAuth.instance.currentUser?.phoneNumber;
    if (phone != null && phone.isNotEmpty) {
      final last4 = phone.length >= 4 ? phone.substring(phone.length - 4) : '';
      return ListTile(
        leading: const Icon(Icons.phone_iphone),
        title: const Text('Phone number'),
        subtitle: Text('Ending in $last4. Only used so friends can find you.'),
      );
    }
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text('Add your phone number', style: text.titleMedium),
          const SizedBox(height: 4),
          Text(
            "Your account doesn't have a phone number yet, so friends who "
            "have your number can't find you here. Add it once and you'll "
            'show up for them.',
            style: text.bodySmall,
          ),
          const SizedBox(height: 12),
          if (_step == _PhoneStep.idle)
            OutlinedButton.icon(
              onPressed: () => setState(() => _step = _PhoneStep.enterNumber),
              icon: const Icon(Icons.add_call),
              label: const Text('Add phone number'),
            ),
          if (_step == _PhoneStep.enterNumber) ...[
            TextField(
              controller: _number,
              keyboardType: TextInputType.phone,
              autofillHints: const [AutofillHints.telephoneNumber],
              decoration: const InputDecoration(
                labelText: 'Mobile number',
                border: OutlineInputBorder(),
              ),
              onSubmitted: (_) => _sendCode(),
            ),
            const SizedBox(height: 10),
            FilledButton(onPressed: _sendCode, child: const Text('Send code')),
          ],
          if (_step == _PhoneStep.enterCode) ...[
            TextField(
              controller: _code,
              keyboardType: TextInputType.number,
              autofillHints: const [AutofillHints.oneTimeCode],
              decoration: const InputDecoration(
                labelText: '6-digit code',
                border: OutlineInputBorder(),
              ),
              onSubmitted: (_) => _link(_code.text.trim()),
            ),
            const SizedBox(height: 10),
            FilledButton(
              onPressed: () => _link(_code.text.trim()),
              child: const Text('Verify'),
            ),
            TextButton(
              onPressed: () => setState(() => _step = _PhoneStep.enterNumber),
              child: const Text('Use a different number'),
            ),
          ],
          if (_step == _PhoneStep.busy)
            const Padding(
              padding: EdgeInsets.all(12),
              child: Center(child: CircularProgressIndicator()),
            ),
          if (_error != null) ...[
            const SizedBox(height: 8),
            Text(
              _error!,
              style: text.bodySmall?.copyWith(
                color: Theme.of(context).colorScheme.error,
              ),
            ),
          ],
        ],
      ),
    );
  }
}

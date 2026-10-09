import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../core/api_client.dart';
import '../state/app_state.dart';
import '../theme.dart';

/// Permanently delete the account and everything the user created.
/// Needs the password again plus typing DELETE.
class DeleteAccountScreen extends StatefulWidget {
  const DeleteAccountScreen({super.key});

  @override
  State<DeleteAccountScreen> createState() => _DeleteAccountScreenState();
}

class _DeleteAccountScreenState extends State<DeleteAccountScreen> {
  final _password = TextEditingController();
  final _confirm = TextEditingController();
  bool _deleting = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _confirm.addListener(() => setState(() {}));
    _password.addListener(() => setState(() {}));
  }

  @override
  void dispose() {
    _password.dispose();
    _confirm.dispose();
    super.dispose();
  }

  bool get _ready =>
      _confirm.text.trim() == 'DELETE' && _password.text.isNotEmpty;

  Future<void> _delete() async {
    setState(() {
      _deleting = true;
      _error = null;
    });
    final navigator = Navigator.of(context);
    try {
      await context.read<AppState>().deleteAccount(_password.text);
      // Signed out: back to the start screen.
      navigator.popUntil((route) => route.isFirst);
    } on ApiException catch (e) {
      setState(() {
        _deleting = false;
        _error = switch (e.statusCode) {
          403 => 'Incorrect password.',
          429 => 'Too many attempts. Please try again later.',
          _ => e.message,
        };
      });
    } catch (_) {
      setState(() {
        _deleting = false;
        _error = 'Could not delete your account. Try again.';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    const red = Color(0xFFC5221F);
    return Scaffold(
      appBar: AppBar(title: const Text('Delete account')),
      body: ListView(
        padding: const EdgeInsets.all(20),
        children: [
          const Text(
            'This permanently deletes your Tijori account. It cannot be '
            'undone.',
            style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
          ),
          const SizedBox(height: 14),
          const Card(
            child: Padding(
              padding: EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('What will be deleted',
                      style: TextStyle(fontWeight: FontWeight.w700)),
                  SizedBox(height: 8),
                  Text('• Every record you created, with its details, '
                      'documents, tasks and guided plans'),
                  Text('• Your family, if you are its only member '
                      '(with its people list)'),
                  Text('• Everything you shared — people lose access'),
                  Text('• Records others shared with you'),
                  Text('• Your encryption keys, Tijori ID and settings'),
                  SizedBox(height: 10),
                  Text(
                    'If others are members of your family, the family stays '
                    'for them; only your records are removed. A security '
                    'log of account activity is kept without your details.',
                    style: TextStyle(color: TijoriTheme.muted, fontSize: 12),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 18),
          TextField(
            controller: _password,
            obscureText: true,
            enabled: !_deleting,
            decoration: const InputDecoration(
              labelText: 'Your password',
              border: OutlineInputBorder(),
            ),
          ),
          const SizedBox(height: 14),
          TextField(
            controller: _confirm,
            enabled: !_deleting,
            decoration: const InputDecoration(
              labelText: 'Type DELETE to confirm',
              border: OutlineInputBorder(),
            ),
          ),
          if (_error != null) ...[
            const SizedBox(height: 10),
            Text(_error!, style: const TextStyle(color: red)),
          ],
          const SizedBox(height: 18),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: red),
            onPressed: _ready && !_deleting ? _delete : null,
            child: Text(_deleting ? 'Deleting…' : 'Delete my account'),
          ),
        ],
      ),
    );
  }
}

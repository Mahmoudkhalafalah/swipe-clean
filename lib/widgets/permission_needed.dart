import 'package:flutter/material.dart';

import '../services/media_service.dart';

class PermissionNeeded extends StatelessWidget {
  const PermissionNeeded({super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(),
      body: Center(
        child: Padding(
          padding: const EdgeInsets.all(32),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.photo_library_outlined, size: 64),
              const SizedBox(height: 16),
              const Text(
                'SwipeClean needs access to your photos and videos to show them. '
                'Nothing leaves your phone.',
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 16),
              FilledButton(onPressed: MediaService.openSettings, child: const Text('Open settings')),
            ],
          ),
        ),
      ),
    );
  }
}

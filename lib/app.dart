import 'package:flutter/material.dart';

import 'services.dart';

/// The ogram app.
class OgramApp extends StatelessWidget {
  const OgramApp({super.key, required this.services});

  final Services services;

  @override
  Widget build(BuildContext context) {
    return ServicesScope(
      services: services,
      child: MaterialApp(
        title: 'ogram',
        home: Scaffold(
          bottomNavigationBar: NavigationBar(
            destinations: const [
              NavigationDestination(
                icon: Icon(Icons.photo_outlined),
                label: 'Photos',
              ),
              NavigationDestination(
                icon: Icon(Icons.photo_library_outlined),
                label: 'Library',
              ),
            ],
          ),
        ),
      ),
    );
  }
}

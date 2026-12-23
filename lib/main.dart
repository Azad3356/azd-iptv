import 'package:flutter/material.dart';
import 'package:media_kit/media_kit.dart';
import 'core/app_state.dart';
import 'ui/common.dart';
import 'ui/home.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  MediaKit.ensureInitialized();
  final app = AppState();
  runApp(AzdApp(app));
  app.init();
  AppLifecycleListener(onShow: app.resumed); // uygulama omru boyunca yasar
}

class AzdApp extends StatelessWidget {
  final AppState app;
  const AzdApp(this.app, {super.key});
  @override
  Widget build(BuildContext context) => AppScope(state: app, child: MaterialApp(title: 'AZD IPTV', debugShowCheckedModeBanner: false, theme: buildTheme(), home: const Root()));
}

// Opt-in check of the phone's mDNS responder against a REAL resolver
// (systemd-resolved / avahi / mDNSResponder) and a real browser. A resolver
// ignores answers from its own host, so the responder runs in a container
// with its own address; see mdns_resolver_check.sh.
//   dart compile exe extension/test/mdns_responder_cli.dart -o /tmp/mdnscli
//   mdnscli <16-hex label>      answers <label>[-x].local, serves HTTP on 47123 for 60 s
import 'dart:io';

import 'package:vauleto/link/link_mdns.dart';

Future<void> main(List<String> args) async {
  final label = args.first;
  final ifs = await NetworkInterface.list(type: InternetAddressType.IPv4);
  final ip = ifs.expand((i) => i.addresses).firstWhere((a) => !a.isLoopback);
  final r = MdnsResponder(labels: () => {label}, addresses: () => [ip]);
  stdout.writeln('responder ${await r.start()} on ${ip.address}');
  final http = await HttpServer.bind(InternetAddress.anyIPv4, 47123);
  http.listen((req) => req.response
    ..headers.set('access-control-allow-origin', '*')
    ..write('hello-from-responder')
    ..close());
  await Future<void>.delayed(const Duration(seconds: 60));
  stdout.writeln('answered ${r.answered}');
  exit(0);
}

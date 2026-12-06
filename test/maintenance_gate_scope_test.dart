import 'package:flutter_test/flutter_test.dart';
import 'package:othli_front/widgets/maintenance_gate.dart';

// El mantenimiento es de la app de ohtli.quest: el inicio de sesión que ohtli.quest/sso entrega a
// un subdominio (Labs, la API) no se frena.
void main() {
  Uri u(String s) => Uri.parse(s);

  test('ohtli.quest/sso hacia un subdominio no queda detrás del mantenimiento', () {
    expect(MaintenanceGate.isSsoLaunch(u('https://ohtli.quest/sso?return=https://labs.ohtli.quest/'), mainHost: true), isTrue);
    expect(MaintenanceGate.isSsoLaunch(u('https://ohtli.quest/sso?return=https://api.ohtli.quest/'), mainHost: true), isTrue);
  });

  test('el resto de ohtli.quest sí queda detrás', () {
    expect(MaintenanceGate.isSsoLaunch(u('https://ohtli.quest/'), mainHost: true), isFalse);
    expect(MaintenanceGate.isSsoLaunch(u('https://ohtli.quest/explorar?return=https://labs.ohtli.quest/'), mainHost: true), isFalse);
    expect(MaintenanceGate.isSsoLaunch(u('https://ohtli.quest/sso'), mainHost: true), isFalse);
    expect(MaintenanceGate.isSsoLaunch(u('https://ohtli.quest/sso?return=https://ohtli.quest/'), mainHost: true), isFalse);
    expect(MaintenanceGate.isSsoLaunch(u('https://ohtli.quest/sso?return=https://evil.com/'), mainHost: true), isFalse);
    expect(MaintenanceGate.isSsoLaunch(u('https://ohtli.quest/sso?return=http://labs.ohtli.quest/'), mainHost: true), isFalse);
  });

  test('fuera del dominio principal no cuenta como SSO', () {
    expect(MaintenanceGate.isSsoLaunch(u('https://labs.ohtli.quest/sso?return=https://api.ohtli.quest/'), mainHost: false), isFalse);
  });
}

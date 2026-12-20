// Keep browser-only imports out of native Flutter test compilation.
import 'local_database_web_encryption_test_stub.dart'
    if (dart.library.js_interop) 'local_database_web_encryption_test_web.dart'
    as browser_test;

void main() => browser_test.main();

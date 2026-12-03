import 'dart:typed_data';

import 'package:brotli_neo/brotli_neo.dart';
import 'package:test/test.dart';

void main() {
  for (final codec in <ByteCodec>[
    const BrotliCodec(),
    const BrotliCodec(fastEncoding: true),
  ]) {
    test('bounded operations and independent results: $codec', () {
      final input = Uint8List.fromList(
        List<int>.generate(1301, (i) => (i * 17) & 255),
      );
      final session = codec.openSession();
      try {
        final encoded = session.encode(input);
        final retained = session.decode(encoded, expectedLength: input.length);
        final target = Uint8List(input.length + 4)
          ..fillRange(0, input.length + 4, 222);
        expect(
          session.decodeInto(
            encoded,
            Uint8List.sublistView(target, 2, 2 + input.length),
            expectedLength: input.length,
          ),
          input.length,
        );
        expect(target, [222, 222, ...input, 222, 222]);
        final storage = Uint8List(8192);
        final written = session.encodeInto(
          input,
          Uint8List.sublistView(storage, 7),
        );
        expect(
          session.decode(
            Uint8List.sublistView(storage, 7, 7 + written),
            maxOutputLength: input.length,
          ),
          input,
        );
        expect(
          () => session.decode(encoded, expectedLength: input.length + 1),
          throwsA(anything),
        );
        expect(
          () => session.decode(encoded, maxOutputLength: input.length - 1),
          throwsA(anything),
        );
        expect(
          () => session.decode(encoded, expectedLength: 2, maxOutputLength: 1),
          throwsRangeError,
        );
        expect(
          () => session.decodeInto(encoded, Uint8List(1)),
          throwsA(anything),
        );
        expect(
          session.decode(session.encode(Uint8List(0)), expectedLength: 0),
          isEmpty,
        );
        expect(retained, input);
      } finally {
        session.close();
      }
    });
  }
}

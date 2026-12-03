/// `dart:convert` `Codec`/`Converter` wrappers for Brotli.
///
/// This is the Compat layer (no blit types): `List<int>` in, `List<int>` out.
/// The decoder converter uses the push-style [BrotliDecoder] for chunked
/// conversion, so a `Stream<List<int>>.transform(BrotliCodec().decoder)` emits
/// decompressed chunks as they become available instead of buffering the whole
/// compressed stream.
///
/// Attach a caller-provided LZ77 compound dictionary through
/// [BrotliDecodeOptions.compoundDictionary] in [BrotliCodec.decodeOptions]; it
/// is honoured by both one-shot and chunked decoding. Serialized shared
/// dictionaries are attached the same way through
/// [BrotliDecodeOptions.sharedDictionary].
library;

import 'dart:convert';
import 'dart:typed_data';

import 'package:blit/convert.dart';

import '../v2/decoder/decoder_v2.dart';
import '../v2/encoder/encoder_v2.dart';
import '../decoder/decoder.dart';
import '../encoder/encoder.dart';
import '../options.dart';

/// Default output-buffer size used by [BrotliDecoderSink].
const int _decoderChunkSize = 64 * 1024;

/// Brotli [Codec] with configurable encoder/decoder options.
///
/// ```dart
/// const codec = BrotliCodec();
/// final compressed = codec.encode(utf8.encode('hello'));
/// final text = codec.decodeToString(compressed);
/// ```
final class BrotliCodec extends Codec<List<int>, List<int>>
    implements ByteCodec, ByteCodecSession {
  @override
  ByteCodecSession openSession() => this;
  @override
  void close() {}

  const BrotliCodec({
    this.fastEncoding = false,
    this.encodeOptions = const BrotliEncodeOptions(),
    this.decodeOptions = const BrotliDecodeOptions(),
  });

  /// Enables the speed-oriented parser for supported qualities and windows.
  final bool fastEncoding;

  /// Options used by [encode]/[encoder].
  final BrotliEncodeOptions encodeOptions;

  /// Options used by [decode]/[decoder].
  final BrotliDecodeOptions decodeOptions;

  @override
  Converter<List<int>, List<int>> get encoder =>
      BrotliEncoderConverter(encodeOptions, fastEncoding);

  @override
  Converter<List<int>, List<int>> get decoder =>
      BrotliDecoderConverter(decodeOptions);

  @override
  Uint8List encode(List<int> input) =>
      encodeBytes(input is Uint8List ? input : Uint8List.fromList(input));

  @override
  Uint8List decode(
    List<int> encoded, {
    int? expectedLength,
    int? maxOutputLength,
  }) {
    final requested = decodeLimit(expectedLength, maxOutputLength);
    final configured = decodeOptions.maxOutputSize;
    final limit =
        configured == null || (requested != null && requested < configured)
        ? requested
        : configured;
    final input = encoded is Uint8List ? encoded : Uint8List.fromList(encoded);
    if (expectedLength != null) {
      decodeLimit(expectedLength, limit);
      final output = Uint8List(expectedLength);
      decodeInto(input, output, expectedLength: expectedLength);
      return output;
    }
    return BrotliDecoderV2.decode(input, options: _withLimit(limit));
  }

  BrotliDecodeOptions _withLimit(int? limit) =>
      limit == decodeOptions.maxOutputSize
      ? decodeOptions
      : BrotliDecodeOptions(
          maxOutputSize: limit,
          eagerOutput: decodeOptions.eagerOutput,
          allowLargeWindow: decodeOptions.allowLargeWindow,
          compoundDictionary: decodeOptions.compoundDictionary,
          preparedDictionary: decodeOptions.preparedDictionary,
          sharedDictionary: decodeOptions.sharedDictionary,
        );

  @override
  int encodeInto(Uint8List input, Uint8List output) =>
      copyCodecOutput(encodeBytes(input), output);

  @override
  int decodeInto(Uint8List input, Uint8List output, {int? expectedLength}) {
    final limit = decodeLimit(expectedLength, output.length)!;
    final destination = limit == output.length
        ? output
        : Uint8List.sublistView(output, 0, limit);
    if (input.buffer == output.buffer &&
        input.offsetInBytes < destination.offsetInBytes + limit &&
        destination.offsetInBytes < input.offsetInBytes + input.length) {
      input = Uint8List.fromList(input);
    }
    return checkDecodedLength(
      BrotliDecoderV2.decodeInto(destination, input, options: decodeOptions),
      expectedLength,
    );
  }

  Codec<List<int>, List<int>> asDartCodec() => this;

  /// Incrementally decodes Dart byte streams.
  Converter<List<int>, List<int>> get streamDecoder => decoder;

  /// Encodes [input] and returns the backing bytes directly.
  Uint8List encodeBytes(Uint8List input) => fastEncoding
      ? BrotliEncoderV2.encode(input, options: encodeOptions)
      : brotliCompress(input, options: encodeOptions);

  /// Decodes [input] and returns the backing bytes directly.
  Uint8List decodeBytes(Uint8List input) => decode(input);

  /// Decodes a Brotli-compressed UTF-8 string.
  String decodeToString(List<int> input, {bool allowMalformed = false}) {
    return utf8.decode(decode(input), allowMalformed: allowMalformed);
  }

  /// UTF-8-encodes [input] and compresses it.
  Uint8List encodeString(String input) {
    return encodeBytes(Uint8List.fromList(utf8.encode(input)));
  }
}

/// One-shot encoder converter (`Converter<List<int>, List<int>>`).
final class BrotliEncoderConverter extends Converter<List<int>, List<int>> {
  const BrotliEncoderConverter([
    this.options = const BrotliEncodeOptions(),
    this.fast = false,
  ]);
  final bool fast;

  final BrotliEncodeOptions options;

  @override
  List<int> convert(List<int> input) {
    final bytes = input is Uint8List ? input : Uint8List.fromList(input);
    return fast
        ? BrotliEncoderV2.encode(bytes, options: options)
        : brotliCompress(bytes, options: options);
  }

  @override
  Sink<List<int>> startChunkedConversion(Sink<List<int>> sink) {
    return BrotliEncoderSink(options, sink, fast: fast);
  }
}

/// One-shot decoder converter (`Converter<List<int>, List<int>>`).
final class BrotliDecoderConverter extends Converter<List<int>, List<int>> {
  const BrotliDecoderConverter([this.options = const BrotliDecodeOptions()]);

  final BrotliDecodeOptions options;

  @override
  List<int> convert(List<int> input) {
    final bytes = input is Uint8List ? input : Uint8List.fromList(input);
    return brotliDecompress(bytes, options: options);
  }

  @override
  Sink<List<int>> startChunkedConversion(Sink<List<int>> sink) {
    return BrotliDecoderSink(options, sink);
  }
}

/// Chunked encoder sink: accumulates input and emits the compressed stream on
/// [close] (Brotli encoding needs the whole block to make decisions).
final class BrotliEncoderSink implements Sink<List<int>> {
  BrotliEncoderSink(this.options, this._sink, {this.fast = false});
  final bool fast;

  final BrotliEncodeOptions options;
  final Sink<List<int>> _sink;
  final BytesBuilder _input = BytesBuilder();
  bool _closed = false;

  @override
  void add(List<int> chunk) {
    if (_closed) {
      throw StateError('BrotliEncoderSink is closed');
    }
    _input.add(chunk);
  }

  @override
  void close() {
    if (_closed) {
      return;
    }
    _closed = true;
    final input = _input.takeBytes();
    _sink.add(
      fast
          ? BrotliEncoderV2.encode(input, options: options)
          : brotliCompress(input, options: options),
    );
    _sink.close();
  }
}

/// Chunked decoder sink: feeds each chunk to a [BrotliDecoder] and emits every
/// available decompressed chunk immediately.
///
/// Errors from the decoder are rethrown from [add]/[close] and leave the
/// downstream sink open (the caller decides how to report the failure).
final class BrotliDecoderSink implements Sink<List<int>> {
  BrotliDecoderSink(this.options, this._sink)
    : _decoder = BrotliDecoder(options: options),
      _buffer = Uint8List(_decoderChunkSize);

  final BrotliDecodeOptions options;
  final Sink<List<int>> _sink;
  final BrotliDecoder _decoder;
  final Uint8List _buffer;
  bool _closed = false;
  bool _done = false;

  @override
  void add(List<int> chunk) {
    if (_closed) {
      throw StateError('BrotliDecoderSink is closed');
    }
    if (_done) {
      return; // streaming semantics: extra input after done is ignored
    }
    // The queue takes bytes by reference; copy because a converter input chunk
    // may be reused by the caller after `add` returns.
    _decoder.addInput(Uint8List.fromList(chunk));
    _pump();
  }

  @override
  void close() {
    if (_closed) {
      return;
    }
    _closed = true;
    _decoder.closeInput();
    final status = _pump();
    if (status == BrotliStatus.needMoreInput) {
      throw StateError(
        'BrotliDecoder requested input after the stream was closed',
      );
    }
    if (!_done) {
      throw StateError('BrotliDecoder did not finish after closeInput');
    }
    _sink.close();
  }

  /// Pumps the decoder until it needs more input or finishes.
  BrotliStatus _pump() {
    while (true) {
      final status = _decoder.decode(_buffer);
      final written = _decoder.bytesWritten;
      if (written > 0) {
        _sink.add(_buffer.sublist(0, written));
      }
      if (status == BrotliStatus.done) {
        _done = true;
        return status;
      }
      if (status == BrotliStatus.needMoreInput) {
        return status;
      }
      if (written == 0) {
        // needMoreOutput without progress: the output buffer must grow.
        throw StateError('BrotliDecoder made no progress with output space');
      }
    }
  }
}

/// Decodes Brotli-compressed [input] as UTF-8.
String brotliDecompressToString(
  List<int> input, {
  BrotliDecodeOptions options = const BrotliDecodeOptions(),
  bool allowMalformed = false,
}) {
  final bytes = input is Uint8List ? input : Uint8List.fromList(input);
  return utf8.decode(
    brotliDecompress(bytes, options: options),
    allowMalformed: allowMalformed,
  );
}

/// UTF-8-encodes [input] and compresses it.
Uint8List brotliCompressString(
  String input, {
  BrotliEncodeOptions options = const BrotliEncodeOptions(),
}) {
  return brotliCompress(
    Uint8List.fromList(utf8.encode(input)),
    options: options,
  );
}

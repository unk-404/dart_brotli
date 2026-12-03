/// Compat API: `Uint8List`/`List<int>` entry points.
///
/// Includes the v0.2 typed-data converters and blit byte facades.
library;

export 'src/common/errors.dart';
export 'src/compat/codec.dart';
export 'src/decoder/decoder.dart';
export 'src/encoder/encoder.dart';
export 'src/encoder/prepared_dictionary.dart' show BrotliPreparedDictionary;
export 'src/encoder/streaming_encoder.dart' show BrotliEncoder;
export 'src/options.dart';
export 'src/v2/decoder/decoder_v2.dart';
export 'src/v2/encoder/encoder_v2.dart';

export 'src/blit_api.dart';

export 'package:blit/bytes.dart' show Bytes, BytesLike, BytesMut;

export 'package:blit/convert.dart'
    show ByteCodec, ByteCodecOperations, ByteCodecSession;

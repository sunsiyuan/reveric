// 职责: 验证 HaryAI 视频走 ModelArk 与 DashScope 协议，图片走 Images 与 Gemini 接口。
// 关联文件:
//   lib/shared/services/ai/video/haryai.dart
//   lib/shared/services/ai/image/new_api.dart
//   lib/shared/models/video/channels.dart
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:reveric/shared/models/ai_provider.dart';
import 'package:reveric/shared/models/video/channels.dart';
import 'package:reveric/shared/models/video/request.dart';
import 'package:reveric/shared/models/video/task_result.dart';
import 'package:reveric/shared/services/ai/image.dart';
import 'package:reveric/shared/services/ai/video/haryai.dart';
import 'package:reveric/shared/utils/storage_paths.dart';

const _png =
    'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAACklEQVR4nGMAAQAABQABDQottAAAAABJRU5ErkJggg==';

final _provider = aiProviderBuiltinById(
  'openai',
)!.copyWith(id: 'haryai-test', builtin: false, type: 'haryai', apiKey: 'key');

http.Response _json(Object body) => http.Response(
  jsonEncode(body),
  200,
  headers: {'content-type': 'application/json'},
);

VideoRequest _request(String model, String resolution) => VideoRequest(
  modelId: model,
  prompt: 'A cat dancing in the rain',
  mode: VideoMode.text,
  resolution: resolution,
  ratio: '16:9',
  audio: true,
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('Seedance submits and polls in the ModelArk format', () async {
    const model = 'dreamina-seedance-2-6-261215';
    final sent = <http.Request>[];
    final transport = MockClient((request) async {
      sent.add(request);
      return _json(
        request.method == 'POST'
            ? {'id': 'task_1'}
            : {
                'id': 'task_1',
                'model': model,
                'status': 'succeeded',
                'content': {'video_url': 'https://api.haryai.com/v.mp4'},
              },
      );
    });
    addTearDown(transport.close);
    final client = haryaiVideoClient(_provider, model, transport);
    final receipt = await client.submitNative(_request(model, '720p'), []);
    final result = await client.queryNative(receipt);

    const tasks = 'https://api.haryai.com/api/v3/contents/generations/tasks';
    expect(sent.map((request) => '${request.method} ${request.url}'), [
      'POST $tasks',
      'GET $tasks/task_1',
    ]);
    expect(sent.first.headers['Authorization'], 'Bearer key');
    expect(jsonDecode(sent.first.body), {
      'model': model,
      'content': [
        {'type': 'text', 'text': 'A cat dancing in the rain'},
      ],
      'resolution': '720p',
      'duration': 5,
      'ratio': '16:9',
      'generate_audio': true,
    });
    expect(result.status, VideoRemoteStatus.succeeded);
    expect(result.videoUrl.toString(), 'https://api.haryai.com/v.mp4');
  });

  test('HappyWan submits and polls in the DashScope format', () async {
    final sent = <http.Request>[];
    final transport = MockClient((request) async {
      sent.add(request);
      return _json({
        'output': {
          'task_id': 'task_2',
          'task_status': request.method == 'POST' ? 'PENDING' : 'RUNNING',
        },
      });
    });
    addTearDown(transport.close);
    final client = haryaiVideoClient(_provider, 'happywan', transport);
    final receipt = await client.submitNative(_request('happywan', '720P'), []);
    final result = await client.queryNative(receipt);

    expect(sent.map((request) => '${request.method} ${request.url}'), [
      'POST https://api.haryai.com/api/v1/services/aigc/video-generation/video-synthesis',
      'GET https://api.haryai.com/api/v1/tasks/task_2',
    ]);
    expect(sent.first.headers['X-DashScope-Async'], 'enable');
    expect(jsonDecode(sent.first.body), {
      'model': 'happywan',
      'input': {'prompt': 'A cat dancing in the rain'},
      'parameters': {
        'reference_task_type': 'auto',
        'resolution': '720P',
        'duration': 5,
        'ratio': '16:9',
        'audio': true,
      },
    });
    expect(result.status, VideoRemoteStatus.running);
  });

  test('a lost submission is reported as unknown and not sent again', () async {
    var calls = 0;
    final transport = MockClient((_) async {
      calls++;
      throw http.ClientException('connection closed');
    });
    addTearDown(transport.close);
    const model = 'doubao-seedance-2-5-260628';
    await expectLater(
      haryaiVideoClient(
        _provider,
        model,
        transport,
      ).submitNative(_request(model, '720p'), []),
      throwsA(
        isA<VideoException>().having(
          (error) => error.code,
          'code',
          VideoErrorCode.submission_unknown,
        ),
      ),
    );
    expect(calls, 1);
  });

  test('video models carry the resolutions HaryAI serves', () {
    Set<String> resolutions(String id) =>
        lookupVideoChannelModel('haryai', id)!.capabilities.resolutions;
    expect(resolutions('doubao-seedance-2-6-261215'), {'720p', '1080p'});
    expect(resolutions('doubao-seedance-2-6-flash-261215'), {
      '480p',
      '720p',
      '1080p',
    });
    expect(resolutions('dreamina-seedance-2-6-flash-261215'), {
      '720p',
      '1080p',
    });
    expect(resolutions('doubao-seedance-2-0-260128'), {
      '480p',
      '720p',
      '1080p',
    });
    expect(
      lookupVideoChannelModel(
        'haryai',
        'dreamina-seedance-2-5-260628',
      )!.capabilities.draft?.completionResolution,
      '1080p',
    );
  });

  group('images', () {
    late Directory dir;
    setUp(() async {
      dir = await Directory.systemTemp.createTemp('reveric-haryai-media-');
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(
            const MethodChannel('plugins.flutter.io/path_provider'),
            (_) async => dir.path,
          );
      await RevericPaths.initialize();
    });
    tearDown(() async {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(
            const MethodChannel('plugins.flutter.io/path_provider'),
            null,
          );
      await dir.delete(recursive: true);
    });

    for (final (model, path, responseFormat) in [
      ('gpt-image-2.6-flare', '/v1/images/generations', null),
      ('dola-seedream-5-5-261028', '/v1/images/generations', 'b64_json'),
      (
        'gemini-nano-banana-3',
        '/v1beta/models/gemini-nano-banana-3:generateContent',
        null,
      ),
    ]) {
      test('$model posts to $path', () async {
        late http.Request sent;
        await http.runWithClient(
          () async {
            final image = await AiImageGenerationService(
              _provider,
              model: model,
            ).generateImage('green tea', size: '1024x1024');
            expect(
              await File(image.localFilePath!).readAsBytes(),
              base64Decode(_png),
            );
          },
          () => MockClient((request) async {
            sent = request;
            return _json(
              path.endsWith('generateContent')
                  ? {
                      'candidates': [
                        {
                          'content': {
                            'parts': [
                              {
                                'inlineData': {
                                  'mimeType': 'image/png',
                                  'data': _png,
                                },
                              },
                            ],
                          },
                        },
                      ],
                    }
                  : {
                      'data': [
                        {'b64_json': _png},
                      ],
                    },
            );
          }),
        );
        expect(sent.url.toString(), 'https://api.haryai.com$path');
        expect(sent.headers['Authorization'], 'Bearer key');
        final body = jsonDecode(sent.body) as Map;
        expect(body['response_format'], responseFormat);
      });
    }
  });
}

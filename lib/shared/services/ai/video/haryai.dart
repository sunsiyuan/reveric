// 职责: 按型号为 HaryAI 选择视频协议：Seedance 走 ModelArk，HappyWan 和 Wan 走 DashScope。
// 关联文件:
//   lib/shared/services/ai/video/task_service.dart
//   lib/shared/services/ai/video/ark.dart
//   lib/shared/services/ai/video/wan.dart
//   lib/shared/models/video/channels.dart
import 'package:http/http.dart' as http;

import '../../../models/ai_provider.dart';
import 'ark.dart';
import 'client.dart';
import 'wan.dart';

// https://haryai.com/en/docs/video
VideoClient haryaiVideoClient(
  AiProvider provider,
  String modelId,
  http.Client transport,
) {
  final endpoint = Uri.parse(provider.effectiveBaseUrl);
  if (modelId.startsWith('happywan') || modelId.startsWith('wan')) {
    return WanVideoClient(
      httpClient: transport,
      providerType: provider.type,
      endpoint: endpoint.replace(path: ''),
      apiKey: provider.effectiveApiKey,
    );
  }
  return ArkVideoClient(
    httpClient: transport,
    providerType: provider.type,
    endpoint: endpoint.replace(path: '/api/v3'),
    apiKey: provider.effectiveApiKey,
  );
}

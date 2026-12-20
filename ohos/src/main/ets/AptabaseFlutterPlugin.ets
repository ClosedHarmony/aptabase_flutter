import {
  FlutterPlugin,
  FlutterPluginBinding
} from '@ohos/flutter_ohos/src/main/ets/embedding/engine/plugins/FlutterPlugin';
import MethodChannel, {
  MethodCallHandler,
  MethodResult
} from '@ohos/flutter_ohos/src/main/ets/plugin/common/MethodChannel';
import MethodCall from '@ohos/flutter_ohos/src/main/ets/plugin/common/MethodCall';
import deviceInfo from '@ohos.deviceInfo';
import i18n from '@ohos.i18n';
import bundleManager from '@ohos.bundle.bundleManager';
import HashMap from '@ohos.util.HashMap';

export default class AptabaseFlutterPlugin implements FlutterPlugin, MethodCallHandler {
  private channel: MethodChannel | null = null;
  private context: Context | null = null;

  getUniqueClassName(): string {
    return "AptabaseFlutterPlugin";
  }

  onAttachedToEngine(binding: FlutterPluginBinding): void {
    this.channel = new MethodChannel(binding.getBinaryMessenger(), "aptabase_flutter/ohos_system_info");
    this.channel.setMethodCallHandler(this);
    this.context = binding.getApplicationContext();
  }

  onDetachedFromEngine(binding: FlutterPluginBinding): void {
    if (this.channel != null) {
      this.channel.setMethodCallHandler(null);
    }
    this.channel = null;
    this.context = null;
  }

  onMethodCall(call: MethodCall, result: MethodResult): void {
    if (call.method != "getSystemInfo") {
      result.notImplemented();
      return;
    }

    if (this.context == null) {
      result.error("context_unavailable", "The OpenHarmony application context is unavailable", "");
      return;
    }

    this.getSystemInfo(result);
  }

  private async getSystemInfo(result: MethodResult): Promise<void> {
    if (this.context == null) {
      result.error("context_unavailable", "The OpenHarmony application context is unavailable", "");
      return;
    }

    try {
      const infoMap: HashMap<string, ESObject> = new HashMap<string, ESObject>();
      const bundleInfo = await bundleManager.getBundleInfoForSelf(
        bundleManager.BundleFlag.GET_BUNDLE_INFO_WITH_APPLICATION
      );
      const applicationInfo = this.context.applicationInfo;

      infoMap.set("osName", "OpenHarmony");
      infoMap.set("osVersion", deviceInfo.displayVersion || deviceInfo.osFullName || "");
      infoMap.set("appVersion", bundleInfo.versionName || "");
      infoMap.set("buildNumber", bundleInfo.versionCode.toString());
      infoMap.set("locale", i18n.getSystemLocale() || "");
      infoMap.set("appName", this.context.resourceManager.getStringSync(applicationInfo.labelId));
      infoMap.set("packageName", applicationInfo.name);
      result.success(infoMap);
    } catch (error) {
      result.error("system_info_failed", "Failed to read OpenHarmony system information", error);
    }
  }
}

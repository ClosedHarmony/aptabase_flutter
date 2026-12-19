import "package:aptabase_flutter/aptabase_flutter.dart";
import "package:flutter_test/flutter_test.dart";

void main() {
  test(
    "builds the self-hosted A-SH endpoint from a host with a trailing slash",
    () {
      final url = Aptabase.getApiUrlForTesting(
        "SH",
        const InitOptions(host: "https://analytics.example.test/"),
      );

      expect(url, Uri.parse("https://analytics.example.test/api/v0/events"));
    },
  );

  test("keeps a self-hosted base path in the A-SH endpoint", () {
    final url = Aptabase.getApiUrlForTesting(
      "SH",
      const InitOptions(host: "https://analytics.example.test/aptabase"),
    );

    expect(
      url,
      Uri.parse("https://analytics.example.test/aptabase/api/v0/events"),
    );
  });
}

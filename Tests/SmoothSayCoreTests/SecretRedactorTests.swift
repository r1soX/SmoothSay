import Foundation
import Testing
import SmoothSayCore

struct SecretTestCase: Sendable {
    let label: String
    let input: String
    let expectedSecret: String
}

private func fakeToken(_ parts: String...) -> String {
    parts.joined()
}

private let slackBotSample = fakeToken("xox", "b-", "123456789012-", "1234567890123-", "aBcDeFgHiJkLmNoPqRsTuVwX")
private let slackUserSample = fakeToken("xox", "p-", "123456789012-", "1234567890123-", "aBcDeFgHiJkLmNoPqRsTuVwX")
private let githubClassicSample = fakeToken("gh", "p_", "1234567890abcdefghijklmnopqrstuvwxyz")
private let githubFineGrainedSample = fakeToken("github_", "pat_", "11ABCDEFG0123456789_abcdefghijklmnop")
private let githubOAuthSample = fakeToken("gh", "o_", "1234567890abcdefghijklmnopqrstuvwxyz")
private let groqSample = fakeToken("gs", "k_", "AbCdEf1234567890GhIjKlMnOpQrStUv")
private let googleSample = fakeToken("AIza", "SyDaGmWKa4JsXZ-HjGw7ISLn_3namBGt123")

private let positiveSecretCases: [SecretTestCase] = [
    SecretTestCase(
        label: "OpenAI project key",
        input: "Use sk-proj-AbCdEf1234567890GhIjKlMnOpQrStUvWxYz for tests",
        expectedSecret: "sk-proj-AbCdEf1234567890GhIjKlMnOpQrStUvWxYz"
    ),
    SecretTestCase(
        label: "OpenAI legacy key",
        input: "Key is sk-1234567890abcdef1234567890abcdef",
        expectedSecret: "sk-1234567890abcdef1234567890abcdef"
    ),
    SecretTestCase(
        label: "OpenAI service key",
        input: "Service sk-svcacct-AbCdEf1234567890GhIjKlMnOp",
        expectedSecret: "sk-svcacct-AbCdEf1234567890GhIjKlMnOp"
    ),
    SecretTestCase(
        label: "Anthropic key",
        input: "Claude key sk-ant-api03-AbCdEf1234567890GhIjKlMnOpQr",
        expectedSecret: "sk-ant-api03-AbCdEf1234567890GhIjKlMnOpQr"
    ),
    SecretTestCase(
        label: "GitHub classic PAT",
        input: "Token \(githubClassicSample)",
        expectedSecret: githubClassicSample
    ),
    SecretTestCase(
        label: "GitHub fine-grained PAT",
        input: "PAT \(githubFineGrainedSample)",
        expectedSecret: githubFineGrainedSample
    ),
    SecretTestCase(
        label: "GitHub OAuth token",
        input: "OAuth \(githubOAuthSample)",
        expectedSecret: githubOAuthSample
    ),
    SecretTestCase(
        label: "Slack bot token",
        input: "Slack bot \(slackBotSample)",
        expectedSecret: slackBotSample
    ),
    SecretTestCase(
        label: "Slack user token",
        input: "Slack user \(slackUserSample)",
        expectedSecret: slackUserSample
    ),
    SecretTestCase(
        label: "AWS access key",
        input: "AWS AKIAIOSFODNN7EXAMPLE configured",
        expectedSecret: "AKIAIOSFODNN7EXAMPLE"
    ),
    SecretTestCase(
        label: "Groq key",
        input: "Groq \(groqSample)",
        expectedSecret: groqSample
    ),
    SecretTestCase(
        label: "Google API key",
        input: "Firebase \(googleSample)",
        expectedSecret: googleSample
    ),
    SecretTestCase(
        label: "JWT token",
        input: "JWT eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9."
            + "eyJzdWIiOiIxMjM0NTY3ODkwIn0."
            + "SflKxwRJSMeKKF2QT4fwpMeJf36POk6yJV_adQssw5c done",
        expectedSecret: "eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9."
            + "eyJzdWIiOiIxMjM0NTY3ODkwIn0."
            + "SflKxwRJSMeKKF2QT4fwpMeJf36POk6yJV_adQssw5c"
    ),
    SecretTestCase(
        label: "Bearer token",
        input: "Header Authorization: Bearer tok_live_9876543210abcdef",
        expectedSecret: "tok_live_9876543210abcdef"
    ),
    SecretTestCase(
        label: "PEM private key",
        input: "Key:\n-----BEGIN PRIVATE KEY-----\nMIIEvQIBADANBgkqhkiG9w0BAQE\n-----END PRIVATE KEY-----",
        expectedSecret: "-----BEGIN PRIVATE KEY-----\nMIIEvQIBADANBgkqhkiG9w0BAQE\n-----END PRIVATE KEY-----"
    ),
    SecretTestCase(
        label: "PEM RSA private key",
        input: "-----BEGIN RSA PRIVATE KEY-----\nMIIEowIBAAKCAQEAtest123\n-----END RSA PRIVATE KEY-----",
        expectedSecret: "-----BEGIN RSA PRIVATE KEY-----\nMIIEowIBAAKCAQEAtest123\n-----END RSA PRIVATE KEY-----"
    ),
    SecretTestCase(
        label: "HTTPS URL credentials",
        input: "Clone https://alice:SuperSecret99@example.com/repo.git now",
        expectedSecret: "alice:SuperSecret99"
    ),
    SecretTestCase(
        label: "Postgres URL credentials",
        input: "DB postgres://dbuser:P4ssw0rd!@db.internal:5432/prod",
        expectedSecret: "dbuser:P4ssw0rd!"
    ),
    SecretTestCase(
        label: "English password=",
        input: "Set password=MySecretPass123! in env",
        expectedSecret: "MySecretPass123!"
    ),
    SecretTestCase(
        label: "English quoted password=",
        input: "Config password=\"S3cr3t Value!\" here",
        expectedSecret: "S3cr3t Value!"
    ),
    SecretTestCase(
        label: "English api_key:",
        input: "Use api_key: custom_key_99887766 for staging",
        expectedSecret: "custom_key_99887766"
    ),
    SecretTestCase(
        label: "English secret:",
        input: "Client secret: top_secret_val_42!",
        expectedSecret: "top_secret_val_42!"
    ),
    SecretTestCase(
        label: "English token=",
        input: "Set access_token=tok_abc_12345678 before running",
        expectedSecret: "tok_abc_12345678"
    ),
    SecretTestCase(
        label: "Russian токен:",
        input: "Вот мой токен: my_ru_token_12345 для теста",
        expectedSecret: "my_ru_token_12345"
    ),
    SecretTestCase(
        label: "Russian пароль:",
        input: "Новый пароль: Qwerty98765! в админке",
        expectedSecret: "Qwerty98765!"
    ),
    SecretTestCase(
        label: "Russian секрет=",
        input: "Запиши секрет=alpha_beta_9911 в конфиг",
        expectedSecret: "alpha_beta_9911"
    ),
]

@Suite("SecretRedactor and SecretStore")
struct SecretRedactorTests {
    @Test("Redacts 20+ positive secret cases across all supported pattern families", arguments: positiveSecretCases)
    func testPositiveSecretRedaction(testCase: SecretTestCase) {
        let result = SecretRedactor.redact(testCase.input)

        #expect(!result.vault.isEmpty, "Expected redaction for \(testCase.label)")
        #expect(!result.sanitizedText.contains(testCase.expectedSecret), "Secret leaked for \(testCase.label)")
        #expect(result.sanitizedText.contains("__SECRET_1__"), "Missing placeholder for \(testCase.label)")

        let restored = SecretRedactor.restore(result.sanitizedText, using: result.vault)
        #expect(restored == testCase.input, "Round-trip mismatch for \(testCase.label)")
    }

    @Test("Does not produce false positives on normal Russian and English prose", arguments: [
        "давай обсудим API и токен авторизации позже",
        "пароль от вайфая не помню",
        "user_id = 42",
        "v1.9.2",
        "Нужно обновить API ключ в документации завтра",
        "Bearer authentication is enabled on all public routes",
        "Please rotate the access token and secret before deploy",
        "Check https://example.com:8080/@username/status for details",
        "password: none",
        "secret: false",
        "токен: не помню сейчас",
        "Build version v2.0.1-beta.3 succeeded with 0 errors",
    ])
    func testNoFalsePositives(input: String) {
        let result = SecretRedactor.redact(input)

        #expect(result.sanitizedText == input)
        #expect(result.vault.isEmpty)
        #expect(result.vault.count == 0)
        #expect(SecretRedactor.restore(result.sanitizedText, using: result.vault) == input)
    }

    @Test("Restores multiple secrets in order and preserves URL structure")
    func testMultipleSecretsRoundTrip() {
        let input = "OpenAI sk-proj-AbCdEf1234567890GhIj, GitHub ghp_1234567890abcdefghijklmnop, "
            + "DB https://admin:Pass1234@db.local/app, пароль: MyPass999!"
        let result = SecretRedactor.redact(input)

        #expect(result.vault.count == 4)
        #expect(result.sanitizedText == "OpenAI __SECRET_1__, GitHub __SECRET_2__, "
            + "DB https://__SECRET_3__@db.local/app, пароль: __SECRET_4__")
        #expect(SecretRedactor.restore(result.sanitizedText, using: result.vault) == input)
    }

    @Test("Restores placeholders even when LLM adds surrounding punctuation or markdown")
    func testRestoreWithSurroundingPunctuation() {
        let input = "Передай sk-ant-api03-AbCdEf1234567890GhIj и токен: sec_token_12345"
        let result = SecretRedactor.redact(input)

        let llmEdited = "Пожалуйста, передай **__SECRET_1__**, а также «__SECRET_2__»."
        let restored = SecretRedactor.restore(llmEdited, using: result.vault)

        #expect(restored == "Пожалуйста, передай **sk-ant-api03-AbCdEf1234567890GhIj**, а также «sec_token_12345».")
    }

    @Test("Handles dropped or corrupted placeholders safely without leaking or crashing")
    func testRestoreWithDroppedOrCorruptedPlaceholder() {
        let input = "Keys: sk-proj-AbCdEf1234567890GhIj and AKIAIOSFODNN7EXAMPLE"
        let result = SecretRedactor.redact(input)
        #expect(result.vault.count == 2)

        // LLM dropped __SECRET_2__ and corrupted a third nonexistent placeholder
        let droppedOutput = "Keys: __SECRET_1__ and __SECRET_99__."
        let restoredDropped = SecretRedactor.restore(droppedOutput, using: result.vault)
        #expect(restoredDropped == "Keys: sk-proj-AbCdEf1234567890GhIj and __SECRET_99__.")
        #expect(!restoredDropped.contains("AKIAIOSFODNN7EXAMPLE"))

        // LLM truncated placeholder syntax
        let corruptedOutput = "Keys: __SECRET_1 and __SECRET_2__"
        let restoredCorrupted = SecretRedactor.restore(corruptedOutput, using: result.vault)
        #expect(restoredCorrupted == "Keys: __SECRET_1 and AKIAIOSFODNN7EXAMPLE")
        #expect(!restoredCorrupted.contains("sk-proj-AbCdEf1234567890GhIj"))
    }

    @Test("Avoids colliding with literal placeholder text already present in input")
    func testLiteralPlaceholderCollisionAvoidance() {
        let input = "Example __SECRET_1__ and real sk-proj-AbCdEf1234567890GhIj"
        let result = SecretRedactor.redact(input)

        #expect(result.sanitizedText == "Example __SECRET_1__ and real __SECRET_2__")
        #expect(SecretRedactor.restore(result.sanitizedText, using: result.vault) == input)
    }

    @Test("Does not double-substitute if secret contains placeholder-like text")
    func testRestoreSinglePassDoesNotExpandSecretContent() {
        let input = "password=\"__SECRET_2__abc\" and key AKIAIOSFODNN7EXAMPLE"
        let result = SecretRedactor.redact(input)

        #expect(SecretRedactor.restore(result.sanitizedText, using: result.vault) == input)
    }

    @Test("Redacts keyword-adjacent values resembling non-numeric placeholders")
    func testRedactsFakePlaceholderLookalikeSecret() {
        let input = "password=__SECRET_REAL_PW__"
        let result = SecretRedactor.redact(input)

        #expect(result.vault.count == 1)
        #expect(result.sanitizedText == "password=__SECRET_1__")
        #expect(!result.sanitizedText.contains("__SECRET_REAL_PW__"))
        #expect(SecretRedactor.restore(result.sanitizedText, using: result.vault) == input)
    }

    @Test("InMemorySecretStore supports save, load, overwrite, delete, and key validation")
    func testInMemorySecretStoreLifecycle() throws {
        let store = InMemorySecretStore()

        #expect(try store.load(key: "openai_api_key") == nil)

        try store.save(key: "openai_api_key", value: "sk-proj-first")
        #expect(try store.load(key: "openai_api_key") == "sk-proj-first")

        try store.save(key: "openai_api_key", value: "sk-proj-second")
        #expect(try store.load(key: "openai_api_key") == "sk-proj-second")

        try store.save(key: "groq_api_key", value: "gsk_other")
        #expect(try store.load(key: "groq_api_key") == "gsk_other")

        try store.delete(key: "openai_api_key")
        #expect(try store.load(key: "openai_api_key") == nil)
        #expect(try store.load(key: "groq_api_key") == "gsk_other")

        // Deleting a missing key should be a safe no-op
        try store.delete(key: "nonexistent_key")

        #expect(throws: SecretStoreError.invalidKey) {
            try store.save(key: "   ", value: "x")
        }
        #expect(throws: SecretStoreError.invalidKey) {
            _ = try store.load(key: "")
        }

        let keychain = KeychainSecretStore(service: "com.smoothsay.tests")
        #expect(keychain.service == "com.smoothsay.tests")
        #expect(throws: SecretStoreError.invalidKey) {
            _ = try keychain.load(key: "")
        }
    }
}

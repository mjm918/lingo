import Foundation

/// Turns a recorded voice note or video into text with ElevenLabs Scribe.
/// The whole recording goes at once, so Scribe hears it all before deciding on each word.
/// Scribe v3 is ElevenLabs' most accurate model for recorded audio.
/// API: POST https://api.elevenlabs.io/v1/speech-to-text
enum SpeechTranscriber {
    static let model = "scribe_v3"

    struct Failure: LocalizedError {
        var errorDescription: String?
    }

    /// Turns 16 kHz mono audio into text. Returns the text and ElevenLabs' language code (like "msa").
    static func transcribe(_ samples: [Float], apiKey: String) async throws -> (text: String, language: String) {
        let boundary = "lingo-\(UUID().uuidString)"
        var body = Data()
        func add(_ text: String) { body.append(Data(text.utf8)) }
        func field(_ name: String, _ value: String) {
            add("--\(boundary)\r\nContent-Disposition: form-data; name=\"\(name)\"\r\n\r\n\(value)\r\n")
        }
        field("model_id", model)
        field("file_format", "pcm_s16le_16") // raw 16 kHz mono 16-bit audio: ElevenLabs answers sooner
        field("tag_audio_events", "false")   // no "(laughter)" in the text to translate
        add("--\(boundary)\r\nContent-Disposition: form-data; name=\"file\"; filename=\"audio.pcm\"\r\n")
        add("Content-Type: application/octet-stream\r\n\r\n")
        body.append(ElevenLabsRealtime.pcm16(samples))
        add("\r\n--\(boundary)--\r\n")

        var request = URLRequest(url: URL(string: "https://api.elevenlabs.io/v1/speech-to-text")!)
        request.httpMethod = "POST"
        request.timeoutInterval = 120
        request.setValue(apiKey, forHTTPHeaderField: "xi-api-key")
        request.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")

        let (data, response) = try await URLSession.shared.upload(for: request, from: body)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        guard status == 200, let json else {
            throw Failure(errorDescription: problem(status: status, json: json))
        }
        return ((json["text"] as? String ?? "").trimmed, json["language_code"] as? String ?? "")
    }

    /// A plain sentence for what ElevenLabs refused.
    private static func problem(status: Int, json: [String: Any]?) -> String {
        let detail = json?["detail"]
        let kind = (detail as? [String: Any])?["status"] as? String ?? ""
        let message = (detail as? [String: Any])?["message"] as? String ?? detail as? String
        if kind == "quota_exceeded" { return "Your ElevenLabs quota is used up." }
        if status == 401 || kind == "invalid_api_key" {
            return "ElevenLabs did not accept the API key. Check it in Settings › Speech."
        }
        if let message, !message.isEmpty { return "ElevenLabs: \(message)" }
        return "ElevenLabs answered with error \(status)."
    }
}

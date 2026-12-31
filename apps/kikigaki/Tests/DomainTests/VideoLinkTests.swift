import Domain
import Testing

@Suite("YouTubeのURL")
struct VideoLinkTests {
  @Test(
    "動画の番号だけを取り出す",
    arguments: [
      "https://www.youtube.com/watch?v=abcDEF_-123&t=42s&list=PL0",
      "https://youtu.be/abcDEF_-123?si=xyz", "youtube.com/live/abcDEF_-123",
      " https://m.youtube.com/watch?app=desktop&v=abcDEF_-123\n",
      "https://www.youtube.com/shorts/abcDEF_-123",
    ])
  func reads(_ text: String) {
    #expect(VideoLink(text)?.url == "https://www.youtube.com/watch?v=abcDEF_-123")
  }

  @Test(
    "ほかの場所や、番号の形でないものは受け取らない",
    arguments: [
      "", "--exec=ls", "file:///etc/passwd", "https://example.com/watch?v=abcDEF_-123",
      "https://youtube.com.example.com/watch?v=abcDEF_-123",
      "https://example.com/?u=https://youtu.be/abcDEF_-123",
      "https://www.youtube.com/@channel/live",
      "https://www.youtube.com/watch?v=short", "https://www.youtube.com/watch?v=abcDEF%20-123",
      "https://youtu.be/あいうえおかきくけこさ",
    ])
  func rejects(_ text: String) {
    #expect(VideoLink(text) == nil)
  }
}

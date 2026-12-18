cask "zhiyue" do
  arch arm: "arm64", intel: "x86_64"

  version "0.2.3"
  sha256 arm:   "88bd7057044b9e640ac424d69d9de52b2a79e88efe57eb7d40178c5d57514990",
         intel: "044665c412eb5a5624c0fc885d2a58d043e636001a91622e4f26eb4a5fa37fbf"

  url "https://github.com/tluo-github/zhiyue/releases/download/v#{version}/Zhiyue-#{version}-#{arch}.zip"
  name "Zhiyue"
  desc "Minimal, free and offline Markdown reader with Highlight.js syntax highlighting and Quick Look"
  homepage "https://github.com/tluo-github/zhiyue"

  depends_on macos: ">= :ventura"

  app "Zhiyue.app"

  uninstall quit: "com.markread.app"

  zap trash: [
    "~/Library/Application Support/Zhiyue",
    "~/Library/Caches/com.markread.app",
    "~/Library/Preferences/com.markread.app.plist",
  ]
end

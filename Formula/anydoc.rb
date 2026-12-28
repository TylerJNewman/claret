class Anydoc < Formula
  desc "Converts documents to Markdown, packaged for Claret from bangedorrunt's source"
  homepage "https://github.com/bangedorrunt/bloody-anydoc"
  url "https://github.com/TylerJNewman/claret/releases/download/anydoc-0.2.5.20261226/anydoc-0.2.5.20261226-macos-arm64.tar.gz"
  version "0.2.5.20261226"
  sha256 "ee472a7d4b5f75ded01cda9b5e964053baec1cf60380c82d46c52830caa499d4"
  license all_of: [
    "MIT",
    "BSD-3-Clause",
    "Unicode-3.0",
    { "Apache-2.0" => { with: "LLVM-exception" } },
    "APAFML",
  ]

  depends_on arch: :arm64
  depends_on macos: :sequoia

  def install
    bin.install "anydoc"
    prefix.install "LICENSE", "THIRD-PARTY.md", "BUILD.txt"
    (prefix/"blood").install Dir["blood/*"]
  end

  def caveats
    <<~EOS
      anydoc is written by bangedorrunt, who did not make or check this package.
      Problems with the package belong at https://github.com/TylerJNewman/claret/issues
    EOS
  end

  test do
    (testpath/"rent.csv").write "place,rent\nHarbour Street,2400\n"
    assert_match "| Harbour Street | 2400 |", shell_output("#{bin}/anydoc rent.csv")
  end
end

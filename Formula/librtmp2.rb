class Librtmp2 < Formula
  desc "Modern RTMP and RTMPS protocol library"
  homepage "https://github.com/OpenRTMP/librtmp2"
  url "https://github.com/OpenRTMP/librtmp2/releases/download/v0.17.4/librtmp2-0.17.4-src.tar.gz"
  sha256 "4c3e48d3c2fbc2d0bb3a080b1290297c1ec065b0c6043499693f3e0de5b6185e"
  license "MIT"

  bottle do
    root_url "https://packages.openrtmp.org/homebrew/librtmp2/0.17.4"
    sha256 cellar: :any, arm64_golden_gate: "a7d8becc10184644068b966b48fcf495e0d15838000d2927ef4061e637909803"
    sha256 cellar: :any, arm64_tahoe:       "df00c48b3961c0a93ebce620bad24bc25ca37fc2e37e7f1e0a203f8c933bba53"
    sha256 cellar: :any, arm64_sequoia:     "2d9a93cade74b4aef5847570def52dec194f112cedcc50867b660603e1590d67"
    sha256 cellar: :any, tahoe:             "6dff55351c54c0dd811c44755b1f79df54d59be235756619809befe36f72fee2"
    sha256 cellar: :any, sequoia:           "4dabd86c57a76406be0ee8f0a5760397dc83d5271e7d8827e2226f6b985e131c"
  end

  depends_on "cbindgen" => :build
  depends_on "pkgconf" => [:build, :test]
  depends_on "rust" => :build
  depends_on "openssl@3"

  def install
    ENV["OPENSSL_DIR"] = Formula["openssl@3"].opt_prefix

    # Releases that ship a Cargo.lock are built with exactly those dependency
    # versions; older source tarballs without one still resolve them.
    locked = File.exist?("Cargo.lock") ? ["--locked"] : []
    system "cargo", "build", "--release", *locked

    unless File.exist?("include/librtmp2/librtmp2.h")
      mkdir_p "include/librtmp2"
      system "cbindgen", "--lang", "c", "--cpp-compat", "--crate", "librtmp2",
             "--output", "include/librtmp2/librtmp2.h"
    end

    include.install "include/librtmp2"
    lib.install "target/release/liblibrtmp2.a"
    lib.install_symlink "liblibrtmp2.a" => "librtmp2.a"

    if OS.mac?
      lib.install "target/release/liblibrtmp2.dylib"
      lib.install_symlink "liblibrtmp2.dylib" => "librtmp2.dylib"
    else
      lib.install "target/release/liblibrtmp2.so"
      lib.install_symlink "liblibrtmp2.so" => "librtmp2.so"
    end

    # OpenSSL's Linux libcrypto.pc carries `ex_libs: -ldl -pthread`.
    # A static consumer needs those too; macOS gets them from
    # libSystem, and linking `-ldl` there would be pointless.
    openssl_private = "-L#{Formula["openssl@3"].opt_lib} -lssl -lcrypto"
    openssl_private += " -ldl -pthread" if OS.linux?

    (lib/"pkgconfig").mkpath
    (lib/"pkgconfig/librtmp2.pc").write <<~EOS
      prefix=#{prefix}
      exec_prefix=${prefix}
      libdir=#{lib}
      includedir=#{include}

      Name: librtmp2
      Description: RTMP and RTMPS protocol library
      Version: #{version}
      Libs: -L${libdir} -lrtmp2
      Libs.private: #{openssl_private}
      Cflags: -I${includedir}
    EOS
  end

  test do
    assert_predicate include/"librtmp2/librtmp2.h", :exist?
    assert_predicate lib/"librtmp2.a", :exist?

    # pkg-config must resolve with only this keg's .pc on the search
    # path: a `Requires.private: openssl` cannot be resolved by users
    # because openssl@3 is keg-only.
    ENV["PKG_CONFIG_LIBDIR"] = (lib/"pkgconfig").to_s
    ENV.delete("PKG_CONFIG_PATH")
    assert_match "-I#{include}", shell_output("pkg-config --cflags librtmp2")
    assert_match "-lssl", shell_output("pkg-config --static --libs librtmp2")

    # `pkg-config --static` only adds the private flags; `-lrtmp2`
    # would still resolve to the shared library installed next to the
    # archive, so link the archive by path and exercise the OpenSSL
    # flags for real.
    (testpath/"consumer.c").write <<~EOS
      #include <librtmp2/librtmp2.h>

      int main(void) {
        if (lrtmp2_version_string() == NULL) {
          return 1;
        }
        // Proves the TLS build is linked, i.e. the OpenSSL flags are
        // required.
        return lrtmp2_tls_supported() == 1 ? 0 : 2;
      }
    EOS
    cflags = shell_output("pkg-config --cflags librtmp2").split

    # 1) The exported `Libs` line must link on its own: a missing
    #    `-lrtmp2` or a wrong `-L` directory fails here. The binary
    #    is not executed because the shared library is not on the
    #    runtime search path.
    system ENV.cc, "consumer.c", "-o", "consumer-shared", *cflags,
           *shell_output("pkg-config --libs librtmp2").split

    # 2) `pkg-config --static` only adds the private flags; `-lrtmp2`
    #    would still resolve to the shared library installed next to
    #    the archive, so link the archive by path and exercise the
    #    OpenSSL flags for real.
    static_libs = shell_output("pkg-config --static --libs librtmp2").split
    static_libs -= ["-lrtmp2"]
    system ENV.cc, "consumer.c", "-o", "consumer", *cflags,
           (lib/"librtmp2.a").to_s, *static_libs
    system "./consumer"
  end
end

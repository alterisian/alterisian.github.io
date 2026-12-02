require "minitest/autorun"
require "net/http"
require "openssl"
require "uri"
require "playwright"

# Reads urls.txt and checks every URL in it:
#   page URLs  -> loaded in Chromium, every large <img> is checked
#   image URLs -> fetched directly (status, content-type, speed)
module Wordans
  ROOT           = __dir__
  URLS_FILE      = File.join(ROOT, "urls.txt")
  PLAYWRIGHT_CLI = File.expand_path("node_modules/.bin/playwright", ROOT)
  HEADLESS       = ENV["HEADLESS"] != "false" # HEADLESS=false ./run.sh to watch the browser
  VERBOSE        = ENV["VERBOSE"] == "1"      # VERBOSE=1 ./run.sh to list every failing image
  IMAGE_EXT      = /\.(jpe?g|png|gif|webp|avif|svg|ico)\z/i
  USER_AGENT     = "Mozilla/5.0 (X11; Linux x86_64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/130.0.0.0 Safari/537.36"

  # filled in by the tests, summarised after the run
  FAILING_IMAGES = []

  def self.urls
    File.readlines(URLS_FILE, chomp: true)
        .map(&:strip)
        .reject { |l| l.empty? || l.start_with?("#") }
  rescue Errno::ENOENT
    abort "✗ #{URLS_FILE} not found. Create it with one URL per line."
  end

  def self.image_url?(url)
    URI.parse(url).path.to_s.match?(IMAGE_EXT)
  rescue URI::InvalidURIError
    false
  end

  # Site chrome (icons, badges, anything under /assets/ or .svg) is not a product image.
  def self.product_image?(src)
    !(src.include?("/assets/") || src.match?(/\.svg(\?|#|\z)/i))
  end

  def self.now
    Process.clock_gettime(Process::CLOCK_MONOTONIC)
  end

  # Direct HTTP request for one image, like a browser would send it.
  def self.fetch_image(url, referer: "https://www.wordans.ca/")
    started = now
    uri = URI.parse(url)
    res = nil
    5.times do
      http = Net::HTTP.new(uri.host, uri.port)
      http.use_ssl = (uri.scheme == "https")
      http.open_timeout = 10
      http.read_timeout = 20
      req = Net::HTTP::Get.new(
        uri.request_uri,
        "User-Agent" => USER_AGENT,
        "Referer" => referer,
        "Accept" => "image/avif,image/webp,image/*,*/*;q=0.8"
      )
      res = http.request(req)
      break unless res.is_a?(Net::HTTPRedirection) && res["location"]
      uri = URI.join(uri.to_s, res["location"])
    end

    elapsed = (now - started).round(2)
    type    = res["content-type"].to_s
    bytes   = res.body.to_s.bytesize
    ok      = res.code == "200" && type.start_with?("image/") && bytes > 0
    label   = ok ? "OK" : "FAIL"
    { ok: ok, summary: "#{label} HTTP #{res.code}, #{type.empty? ? 'no content-type' : type}, #{bytes} bytes, #{elapsed}s" }
  rescue Net::OpenTimeout, Net::ReadTimeout
    { ok: false, summary: "FAIL timeout, no response after #{(now - started).round(1)}s" }
  rescue SocketError, SystemCallError, OpenSSL::SSL::SSLError, EOFError => e
    { ok: false, summary: "FAIL #{e.class}: #{e.message}" }
  end
end

class UrlsTest < Minitest::Test
  # one test per line in urls.txt
  Wordans.urls.each_with_index do |url, i|
    slug = url.gsub(/[^a-z0-9]+/i, "_")[0, 50]
    define_method(format("test_%02d_%s", i + 1, slug)) do
      Wordans.image_url?(url) ? check_image(url) : check_page(url)
    end
  end

  def check_image(url)
    puts "\n  Image: #{url}"
    result = Wordans.fetch_image(url)
    puts "  #{result[:summary]}"
    Wordans::FAILING_IMAGES << url unless result[:ok]
    assert result[:ok], "Image check failed (#{result[:summary]}): #{url}"
  end

  def check_page(url)
    puts "\n  Page: #{url}"
    Playwright.create(playwright_cli_executable_path: Wordans::PLAYWRIGHT_CLI) do |pw|
      browser = pw.chromium.launch(headless: Wordans::HEADLESS)
      begin
        page = browser.new_page
        page.set_default_timeout(60_000)

        failed  = [] # { desc:, url: } image requests that errored
        pending = {} # image url => time the request started (removed when it finishes)

        page.on("request", ->(req) {
          pending[req.url] = Wordans.now if req.resource_type == "image"
        })
        page.on("requestfinished", ->(req) { pending.delete(req.url) })
        page.on("requestfailed", ->(req) {
          pending.delete(req.url)
          failed << { desc: "FAILED (#{req.failure})", url: req.url } if req.resource_type == "image"
        })
        page.on("response", ->(res) {
          next unless res.request.resource_type == "image"
          failed << { desc: "HTTP #{res.status}", url: res.url } if res.status >= 400
        })

        # "networkidle" never fires on pages with chat widgets/analytics,
        # so wait for the DOM, then give the page a bounded time to settle.
        page.goto(url, waitUntil: "domcontentloaded")
        begin
          page.wait_for_load_state(state: "load", timeout: 15_000)
        rescue Playwright::TimeoutError
          puts "  Note: page 'load' event did not fire within 15s (some resources are still in flight)"
        end

        # scroll to the bottom to trigger lazy loading, then let requests settle
        40.times do
          at_bottom = page.evaluate(<<~JS)
            () => {
              window.scrollBy(0, 800);
              return window.scrollY + window.innerHeight >= document.documentElement.scrollHeight - 5;
            }
          JS
          break if at_bottom
          sleep 0.4
        end
        sleep 3

        imgs = page.evaluate(<<~JS)
          () => [...document.querySelectorAll("img")]
            .filter(i => { const r = i.getBoundingClientRect(); return r.width > 100 || r.height > 100; })
            .map(i => ({
              src: i.currentSrc || i.src || i.outerHTML.slice(0, 120),
              broken: !i.complete || i.naturalWidth === 0
            }))
        JS

        product         = imgs.select { |i| Wordans.product_image?(i["src"]) }
        broken_product  = product.select { |i| i["broken"] }.map { |i| i["src"] }
        broken_other    = (imgs - product).select { |i| i["broken"] }.map { |i| i["src"] }
        failed_product  = failed.select { |f| Wordans.product_image?(f[:url]) }
        failed_other    = failed - failed_product
        pending_product = pending.select { |u, _| Wordans.product_image?(u) }
                                 .map { |u, t| [u, (Wordans.now - t).round(1)] }

        show = lambda do |title, items|
          next if items.empty?
          shown = Wordans::VERBOSE ? items : items.first(5)
          puts "  #{title} (#{items.size}):"
          shown.each { |l| puts "    #{l}" }
          puts "    ... #{items.size - shown.size} more (VERBOSE=1 lists all)" if items.size > shown.size
        end

        puts "  Large images: #{imgs.size} (product: #{product.size}, site chrome: #{imgs.size - product.size})"
        show.call("Failed product image requests", failed_product.map { |f| "#{f[:desc]}  #{f[:url]}" })
        show.call("Product image requests that never got a response", pending_product.map { |u, s| "waiting #{s}s  #{u}" })
        show.call("Broken product images in the page", broken_product)
        show.call("Ignored: broken site-chrome images", broken_other)
        show.call("Ignored: failed site-chrome requests", failed_other.map { |f| "#{f[:desc]}  #{f[:url]}" })

        Wordans::FAILING_IMAGES.concat(
          failed_product.map { |f| f[:url] } + pending_product.map(&:first) + broken_product
        )

        problems = []
        problems << "no product images rendered on the page at all" if product.empty?
        problems << "#{failed_product.size} product image request(s) failed (4xx/5xx/network)" unless failed_product.empty?
        problems << "#{pending_product.size} product image request(s) never got a response" unless pending_product.empty?
        problems << "#{broken_product.size} product image(s) did not load in the page" unless broken_product.empty?
        assert problems.empty?, "#{url}\n  - #{problems.join("\n  - ")}"
      ensure
        browser.close
      end
    end
  end
end

# After the run: hand back one failing image URL so it can be tested on its own.
Minitest.after_run do
  urls   = Wordans::FAILING_IMAGES.uniq.select { |u| u.start_with?("http") }
  sample = urls.first
  next unless sample

  puts "\nSample failing image URL (#{urls.size} failing in total):\n  #{sample}"
  if Wordans.urls.include?(sample)
    puts "  (already in urls.txt)"
  elsif $stdin.tty?
    print "Add it to urls.txt so it is tested directly on the next run? [y/N] "
    if $stdin.gets.to_s.strip.downcase.start_with?("y")
      File.open(Wordans::URLS_FILE, "a") do |f|
        f.puts
        f.puts "# failing image found by a run on #{Time.now.strftime('%d/%m/%Y %H:%M')}"
        f.puts sample
      end
      puts "  Added."
    end
  else
    puts "  Add it to urls.txt to test it directly."
  end
end

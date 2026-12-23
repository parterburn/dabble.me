# frozen_string_literal: true

require "rails_helper"
require "zip"

RSpec.describe AppleJournalImporter do
  include_context "has all objects"

  let(:dir) { Dir.mktmpdir }
  let(:tiny_jpeg) { Vips::Image.black(8, 8, bands: 3).copy(interpretation: :srgb).jpegsave_buffer }

  after { FileUtils.rm_rf(dir) }

  # The markup Apple writes, unbalanced tags included: the page's own divs are
  # dropped into the first paragraph of a "Cocoa HTML Writer" document.
  def page(header:, title: "", assets: "", prompt: "", body: "")
    <<~HTML
      <!DOCTYPE html PUBLIC "-//W3C//DTD HTML 4.01//EN" "http://www.w3.org/TR/html4/strict.dtd">
      <html>
      <head>
      <meta http-equiv="Content-Type" content="text/html; charset=utf-8">
      <meta name="Generator" content="Cocoa HTML Writer">
      <style type="text/css">
      p.p2 {margin: 10.0px 0.0px 0.0px 0.0px; font: 14.0px '.AppleSystemUIFont'}
      span.s2 {font-family: 'UICTFontTextStyleShortBody'; font-weight: normal; font-style: normal; font-size: 14.00px}
      span.s3 {font-family: 'UICTFontTextStyleShortEmphasizedBody'; font-weight: bold; font-style: normal}
      span.s4 {font-family: 'UICTFontTextStyleShortItalicBody'; font-weight: normal; font-style: italic}
      </style>
      </head>
      <body>
      <p class="p1"><span class="s1"><div class='pageContainer'>    <div class="pageHeader">#{header}</div>    <div class="assetGrid">#{assets}</div>#{prompt}<div class='title'>#{title}</div><div class='bodyText'></span></p>
      #{body}
      </body>
      </html>
    HTML
  end

  def asset(file, type: "photo")
    %(<div id="A" class="gridItem assetType_#{type} " >\n<img src="../Resources/#{file}" class="asset_image"/></div>)
  end

  def text(string)
    %(<p class="p2"><span class="s2">#{string}</span></p>)
  end

  def import(files)
    path = File.join(dir, "#{SecureRandom.hex}.zip")
    Zip::File.open(path, create: true) do |zip|
      files.each { |name, bytes| zip.get_output_stream("AppleJournalEntries/#{name}") { |f| f.write(bytes) } }
    end
    described_class.new(user: paid_user, path: path).import!
  end

  it "imports the title, prompt and formatted writing on the day it was written" do
    result = import(
      "index.html" => "<html><body><a href='Entries/2026-01-31_Trail.html'>Trail</a></body></html>",
      "Entries/2026-01-31_Trail.html" => page(
        header: "Friday, January 30, 2026",
        title: "Trail &amp; Ridge",
        prompt: "<div class='reflectionPrompt reflectionType_1'>What made you smile?</div>",
        body: <<~HTML
          #{text('Cold, but </span><span class="s3">lovely</span><span class="s2"> and </span><span class="s4">quiet</span><span class="s2">.')}
          <p class="p3"><span class="s2"></span><br></p>
          <ul class="ul1"><li class="li1"><span class="s2">Coffee</span></li><li class="li1"><span class="s2">Snow</span></li></ul>
          #{text('See <a href="https://example.com/?a=1&amp;b=2">the map</a>')}
        HTML
      )
    )

    expect(result.to_h).to eq(imported: 1, skipped: [], errors: [])
    entry = paid_user.existing_entry("2026-01-30")
    expect(entry.inspiration.category).to eq("Apple Journal")
    expect(entry.body).to eq(
      "<p><em>What made you smile?</em></p><p><strong>Trail &amp; Ridge</strong></p>" \
      "<p>Cold, but <strong>lovely</strong> and <em>quiet</em>.</p>" \
      "<ul><li>Coffee</li><li>Snow</li></ul>" \
      '<p>See <a href="https://example.com/?a=1&amp;b=2">the map</a></p>'
    )
  end

  # The markup around a drawing and the prompt after it, from a real export.
  it "sets off prompts inside the writing and drops invisible characters" do
    body = <<~HTML
      #{text('Went for a walk.')}
      <p class="p1"><span class="s3">\u200B</span><span class="s1">    <div class="followUpPrompt">Who did you see?</div></span></p>
      <p class="p3"><span class="s1"></span><br></p>
    HTML
    import("Entries/2026-12-15.html" => page(header: "Tuesday, December 15, 2026", body: body))

    expect(paid_user.existing_entry("2026-12-15").body).to eq("<p>Went for a walk.</p><p><em>Who did you see?</em></p>")
  end

  it "joins a day's entries in the order they were written" do
    header = "Thursday, December 18, 2025"
    result = import(
      "index.html" => "<a href='Entries/2025-12-19.html'>x</a><a href='Entries/2025-12-18_A%20late%20one.html'>x</a><a href='Entries/2025-12-18_Zoo.html'>x</a>",
      "Entries/2025-12-18_A late one.html" => page(header: header, body: text("Evening")),
      "Entries/2025-12-18_Zoo.html" => page(header: header, body: text("Morning")),
      "Entries/2025-12-19.html" => page(header: "Friday, December 19, 2025", body: text("Next day"))
    )

    expect(result.imported).to eq(2)
    expect(paid_user.existing_entry("2025-12-18").body).to eq("<p>Morning</p><hr><p>Evening</p>")
  end

  it "leaves days already written in Dabble Me alone" do
    paid_user.entries.create!(date: Date.new(2025, 6, 9), body: "<p>Mine</p>")

    result = import("Entries/2025-06-09.html" => page(header: "Monday, June 9, 2025", body: text("Theirs")))

    expect(result.imported).to eq(0)
    expect(result.skipped).to eq(["Entry already exists for 2025-06-09"])
    expect(paid_user.existing_entry("2025-06-09").body).to eq("<p>Mine</p>")
  end

  it "writes no markup from the page beyond its own tags" do
    import("Entries/2025-06-09.html" => page(
      header: "Monday, June 9, 2025",
      title: "<img src=x onerror=alert(1)>Hi",
      body: text('<script>alert(1)</script>&lt;b&gt; <a href="javascript:alert(1)" onclick="x()">link</a><img src="https://tracker.example/x.gif">')
    ))

    expect(paid_user.existing_entry("2025-06-09").body).to eq("<p><strong>Hi</strong></p><p>&lt;b&gt; link</p>")
  end

  it "keeps entries whose title puts dots in the file name" do
    result = import("Entries/2025-06-09_Well....html" => page(header: "Monday, June 9, 2025", body: text("Hm")))

    expect(result.imported).to eq(1)
  end

  it "says so when the ZIP isn't an Apple Journal export" do
    expect { import("Journal.json" => "{}") }.to raise_error(ArgumentError, /No Apple Journal entries/)
  end

  it "reports a page it can't date and imports the rest" do
    result = import(
      "Entries/Untitled.html" => page(header: "miércoles", body: text("When?")),
      "Entries/2025-06-09.html" => page(header: "Monday, June 9, 2025", body: text("Then"))
    )

    expect(result.imported).to eq(1)
    expect(result.errors).to eq(["Untitled.html: couldn't read its date"])
  end

  describe "photos" do
    let(:header) { "Monday, June 9, 2025" }
    let(:attached) { [] }

    before do
      paths = attached
      allow_any_instance_of(described_class).to receive(:attach_photos!) do |_importer, _entry, photo_paths|
        paths.concat(photo_paths.map { |path| File.basename(path) })
      end
    end

    it "takes photos and Live Photos, not maps, videos or links" do
      assets = [asset("ONE.jpg"), asset("MAP.jpg", type: "multiPinMap"), asset("TWO.jpg", type: "livePhoto"), asset("LINK.jpg", type: "link")].join
      files = %w[ONE MAP TWO LINK].to_h { |name| ["Resources/#{name}.jpg", tiny_jpeg] }

      result = import(files.merge("Entries/2025-06-09.html" => page(header: header, assets: assets)))

      expect(result.imported).to eq(1)
      expect(attached).to eq(%w[ONE.jpg TWO.jpg])
    end

    it "adds a drawing after the photos" do
      drawing = "<p class=\"p1\"><span class=\"s1\"><div class=\"anchoredAttachment center\">#{asset('DRAWING.jpg', type: 'drawing')}</div></span></p>"
      files = %w[DRAWING ONE].to_h { |name| ["Resources/#{name}.jpg", tiny_jpeg] }

      import(files.merge("Entries/2025-06-09.html" => page(header: header, assets: asset("ONE.jpg"), body: drawing)))

      expect(attached).to eq(%w[ONE.jpg DRAWING.jpg])
    end

    it "ignores links that leave the export" do
      assets = asset("../../../../../../etc/passwd.jpg") + asset("missing.jpg")

      result = import("Entries/2025-06-09.html" => page(header: header, assets: assets))

      expect(result.skipped).to eq(["No text or photos for 2025-06-09"])
      expect(attached).to be_empty
    end
  end

  describe "saving photos" do
    let(:header) { "Monday, June 9, 2025" }

    it "makes one collage of several photos" do
      allow_any_instance_of(ImageUploader).to receive(:cache!)
      allow_any_instance_of(ImageUploader).to receive(:store!)
      expect(CollageGenerator).to receive(:new).with(hash_including(allow_local_paths: true)).and_call_original

      result = import(
        "Resources/ONE.jpg" => tiny_jpeg, "Resources/TWO.jpg" => tiny_jpeg,
        "Entries/2025-06-09.html" => page(header: header, assets: asset("ONE.jpg") + asset("TWO.jpg"), body: text("Two photos"))
      )

      expect(result.to_h).to eq(imported: 1, skipped: [], errors: [])
    end

    it "keeps a storage error's details out of the report" do
      allow_any_instance_of(ImageUploader).to receive(:cache!).and_raise(Excon::Error::Timeout, "PUT /secret")

      result = import(
        "Resources/ONE.jpg" => tiny_jpeg,
        "Entries/2025-06-09.html" => page(header: header, assets: asset("ONE.jpg"), body: text("Still here"))
      )

      expect(result.imported).to eq(1)
      expect(result.errors).to eq(["2025-06-09: imported without its photo (it couldn't be saved)"])
    end

    it "keeps the writing when the photo can't be used" do
      result = import(
        "Resources/ONE.jpg" => "not a photo",
        "Entries/2025-06-09.html" => page(header: header, assets: asset("ONE.jpg"), body: text("Still here"))
      )

      expect(result.imported).to eq(1)
      expect(result.errors.join).to match(/2025-06-09: imported without its photo/)
      expect(paid_user.existing_entry("2025-06-09").body).to eq("<p>Still here</p>")
    end
  end
end

# What the two `extract_pdf` generations share: they read Ai::PdfReading::Unit
# items, batched by cost, and send each batch as text, page images or the PDF itself.
module Ai::PdfReading::Pages
  extend ActiveSupport::Concern

  # Schema fields both generations allow the model to leave empty.
  NULLABLE_STRING = { type: %w[string null] }.freeze
  NULLABLE_NUMBER = { type: %w[number null] }.freeze

  included do
    feature :extract_pdf
    batch :units
  end

  attr_reader :content, :filename

  # units: Ai::PdfReading::Unit, all one way; content: the PDF's bytes. document_units: every unit
  # of the document, when `units` is only what's left of it (Ai::PdfReading#read's lookahead), so
  # the label never calls a part the whole document and its count the statement's.
  def initialize(units:, content:, family:, filename: "document.pdf", user: nil, document_units: units)
    super(family:, user:)
    @units, @content, @filename, @document_units = units, content, filename, document_units
  end

  def arguments = { units: @units, content: @content, filename: @filename, document_units: @document_units }

  def way = items.first&.way

  def item_cost(unit) = unit.cost

  def needs = { images: %i[vision], pdf: %i[documents] }.fetch(way, [])

  def prompt_locals
    texts = items.select(&:text?)
    { text: texts.any? ? texts.map { "--- Page #{_1.first_page} ---\n#{_1.text}" }.join("\n\n") : nil, page_label: }
  end

  # Pages are rendered here, for this batch only, by the hardened pdftoppm. A batch split to fit
  # a model can hold pages that aren't contiguous (2 and 4), so only its own pages are sent.
  def attachments
    case way
    when :pdf then [ Ai::Attachment.pdf(content, filename:) ]
    when :images
      # A batch can hold pages that aren't contiguous (2 and 4): pass the exact numbers, so a
      # page between two of the batch's is never rendered or can fail it (a page too large, say).
      wanted = items.flat_map { (_1.first_page.._1.last_page).to_a }.uniq.sort
      Pdf::PageImages.render(content, pages: wanted).zip(wanted).map do |png, page|
        Ai::Attachment.png(png, filename: "page-#{page}.png")
      end
    else []
    end
  end

  private
    def page_label
      first, last = items.first&.first_page, items.last&.last_page
      pages = first == last ? "page #{first}" : "pages #{first}-#{last}"
      return "#{pages}, the whole document" if items.size == @document_units.size

      "#{pages} of #{@document_units.filter_map(&:last_page).max}, part of the document"
    end
end

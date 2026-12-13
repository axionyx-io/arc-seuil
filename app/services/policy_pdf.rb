# frozen_string_literal: true

require "prawn"

# PDF d'un règlement dans une langue (ADM-07), joint aux e-mails d'invitation (VIS-03/NOT-02) et téléchargeable
# depuis le back-office. Même document que l'écran (SeuilDoc, ADR-0030 ; Markdown d'avant la V2 converti sans perte),
# polices Unicode (PdfFonts).
class PolicyPdf
  def initialize(policy, locale)
    @policy = policy
    @locale = Tenant::SUPPORTED_LOCALES.include?(locale.to_s) ? locale.to_s : I18n.default_locale.to_s
  end

  def filename
    "#{@policy.kind}-v#{@policy.version}-#{@locale}.pdf"
  end

  def render
    pdf = Prawn::Document.new(page_size: "A4", margin: 50, info: { Title: @policy.title(@locale), Creator: "Arc Seuil" })
    printable = PdfFonts.apply!(pdf)
    pdf.font_size(10)
    pdf.text printable.call(@policy.title(@locale)), size: 18, style: :bold
    pdf.text printable.call(I18n.t("policies.pdf.version", version: @policy.version, days: @policy.validity_days, locale: @locale)), color: "555555"
    pdf.move_down 12
    RichText::PrawnRenderer.new(@policy.rich_document(@locale), values: { "tenant.name" => ActsAsTenant.current_tenant&.name },
                                                                assets: RichTextAsset.resolver).draw(pdf, printable: printable)
    pdf.render
  end
end

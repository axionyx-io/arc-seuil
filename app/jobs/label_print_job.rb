# frozen_string_literal: true

# Impression d'une étiquette sur une imprimante de serveur (INT-06 : adaptateur d'impression autre que le navigateur,
# par exemple IPP quand Q3 l'indiquera), en job sous la portée de l'entité ; une panne est reprise, jamais perdue en
# silence. Avec l'adaptateur « browser » (défaut), l'étiquette est imprimée par le poste ou l'iPad, pas ici.
class LabelPrintJob < ApplicationJob
  queue_as :default

  retry_on Seuil::Adapters::Printing::Base::Unavailable, wait: :polynomially_longer, attempts: 5 do |job, error|
    Seuil::Audit.record("label.failed", subject: job.arguments.first, after: { "reason" => error.class.name.demodulize })
  end

  def perform(check_in, origin = "auto")
    adapter = Seuil::Adapters.for(:printing, tenant: check_in.tenant)
    printer = printer_for(adapter, check_in)
    job = adapter.print_label(StringIO.new(LabelPdf.new(check_in).render), printer: printer)
    Seuil::Audit.record("label.printed", subject: check_in, after: { "origin" => origin, "adapter" => adapter.label, "status" => job.status })
  end

  private

  # Imprimante du kiosque de l'arrivée (kiosks.printer_name) si elle existe, sinon la première du site.
  def printer_for(adapter, check_in)
    printers = adapter.printers(check_in.site)
    printers.find { |p| p.name == check_in.kiosk&.printer_name } || printers.first
  end
end

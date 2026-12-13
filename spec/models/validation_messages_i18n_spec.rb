# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : ADM-09, §7.5 (interface en FR/DE/EN, rien de technique) —, ordre d'Axionyx du
# 28/11, lot C : l'écran Rôles affichait « Group dn est déjà utilisé(e) » (nom d'attribut anglais humanisé, « (e) »
# du message de rails-i18n). Chaque attribut validé de chaque modèle a un nom dans les trois langues (propre au modèle,
# sinon commun : attributes.<attribut>), et aucun message de validation ne garde « (e) », « (s) » ni « un(e) ».
RSpec.describe "Messages de validation traduits (FR/DE/EN)", :roles do # rubocop:disable RSpec/DescribeClass -- parcourt tous les modèles, pas une classe
  let(:locales) { %i[fr de en] }

  def validated_attributes
    Rails.application.eager_load!
    ApplicationRecord.descendants.reject(&:abstract_class?).flat_map do |model|
      # Attributs chiffrés compris : leurs validations de taille n'existent que selon la configuration chargée.
      (model.validators.flat_map(&:attributes).map(&:to_s) + model.encrypted_attributes.to_a.map(&:to_s)).uniq.map { |attribute| [ model, attribute ] }
    end
  end

  def strings(value) = value.is_a?(Hash) ? value.values.flat_map { |v| strings(v) } : Array(value).grep(String)

  it "nomme chaque attribut validé de chaque modèle dans les trois langues (jamais le nom technique humanisé)" do
    missing = validated_attributes.flat_map do |model, attribute|
      locales.reject do |locale|
        I18n.exists?("activerecord.attributes.#{model.model_name.i18n_key}.#{attribute}", locale) ||
          I18n.exists?("attributes.#{attribute}", locale)
      end.map { |locale| "#{locale} #{model.model_name.i18n_key}.#{attribute}" }
    end
    expect(missing).to be_empty, "attributs sans nom traduit (#{missing.size}) : #{missing.first(40).join(', ')}"
  end

  it "n'écrit jamais « (e) », « (s) » ni « un(e) » dans un message de validation ou d'aide de formulaire" do
    offending = locales.flat_map do |locale|
      %w[errors activerecord.errors activemodel.errors helpers].flat_map do |scope|
        strings(I18n.t(scope, locale: locale, default: {})).grep(/\((e|s|en|n)\)/).map { |text| "#{locale} #{scope} : #{text}" }
      end
    end
    expect(offending).to be_empty, offending.join("\n")
  end

  it "dit un doublon de correspondance de groupe en clair, dans chaque langue" do
    acme = create(:tenant, :acme)
    Seuil::Permissions.install_built_in_roles!
    dn = "cn=seuil-admins,ou=groups,dc=acme,dc=example"
    duplicate = with_tenant(acme) do
      admin = Role.built_in.find_by!(key: "admin")
      GroupRoleMapping.create!(group_dn: dn, role: admin)
      GroupRoleMapping.new(group_dn: dn.upcase, role: admin).tap(&:validate)
    end
    expected = { fr: "Groupe de l'annuaire (DN) existe déjà", de: "Verzeichnisgruppe (DN) ist bereits vergeben",
                 en: "Directory group (DN) has already been taken" }
    expected.each do |locale, message|
      expect(I18n.with_locale(locale) { duplicate.errors.full_messages }).to eq([ message ])
    end
  end
end

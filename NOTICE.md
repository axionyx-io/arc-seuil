# Composants tiers

Arc Seuil Community est distribué sous la licence AGPL-3.0 ([LICENSE](LICENSE)). L'image Docker construite par le
`Dockerfile` contient aussi les composants ci-dessous : des programmes distincts, agrégés avec Arc Seuil, chacun sous sa
propre licence.

| Composant | Version et origine | Licence | Texte de la licence |
|---|---|---|---|
| Client MySQL d'Oracle (`mysql`, `mysqldump`, `mysqladmin`) | 8.4.11, copiés de l'image officielle `mysql:8.4.11@sha256:0f51e63e537a1f176423fa03ef559aabe6fa4372a53160a44bc7e75da7d15364` vers `/opt/mysql-client/bin` (`Dockerfile`, `MYSQL_CLIENT_IMAGE`) | GPL-2.0, avec l'exception Universal FOSS Exception 1.0 | `/opt/mysql-client/LICENSE` dans l'image, copié avec le client depuis l'image officielle (identique au fichier `LICENSE` du code source de MySQL 8.4.11), et `/opt/mysql-client/README` |
| MariaDB Connector/C (`libmariadb3`), chargé par la gem `mysql2` | paquet Debian bookworm installé par le `Dockerfile` | principalement LGPL-2+ (section `Files: libmariadb/*`) ; quelques fichiers sous d'autres licences libres (BSD-2-Clause…) : voir le fichier de licence Debian | fichier de licence Debian du paquet installé, `/usr/share/doc/libmariadb3/copyright` dans l'image (paquet installé : `1:10.11.19-0+deb12u1`) |
| Thruster | gem 0.1.27 (`Gemfile.lock`) | MIT | fichier `MIT-LICENSE` de la gem |
| Polices DejaVu Sans (`DejaVuSans-Bold.ttf`, `DejaVuSans-BoldOblique.ttf`, `DejaVuSans-Oblique.ttf`, `DejaVuSans.ttf`) | `vendor/fonts/` | licence Bitstream Vera ; les modifications DejaVu sont dans le domaine public | [vendor/fonts/LICENSE-DejaVu.txt](vendor/fonts/LICENSE-DejaVu.txt) |
| Polices standard de pdf.js : Foxit (`FoxitDingbats.pfb`, `FoxitFixed*.pfb`, `FoxitSerif*.pfb`, `FoxitSymbol.pfb`) | paquet npm `pdfjs-dist` 6.5.438 (`package-lock.json`), dossier `standard_fonts/` ; servies par Arc Seuil (fichiers du paquet Vite, `public/vite/`) à l'aperçu de l'import PDF | BSD-3-Clause (PDFium Authors) | [vendor/fonts/LICENSE-pdfjs-Foxit.txt](vendor/fonts/LICENSE-pdfjs-Foxit.txt) (copie de `standard_fonts/LICENSE_FOXIT`) |
| Polices standard de pdf.js : Liberation Sans (`LiberationSans-Regular.ttf`, `-Bold`, `-Italic`, `-BoldItalic`) | même origine que la ligne précédente | GPL-2.0 avec exception de police (Red Hat, Liberation Font Software), version 1.07.4 (relevée dans les fichiers) ; sources : archive amont `fonts-liberation_1.07.4.orig.tar.gz` (dossier `src/`), <https://deb.debian.org/debian/pool/main/f/fonts-liberation/> ; le dépôt <https://github.com/liberationfonts/liberation-fonts> ne publie que les versions 2.x | [vendor/fonts/LICENSE-pdfjs-Liberation.txt](vendor/fonts/LICENSE-pdfjs-Liberation.txt) (copie de `standard_fonts/LICENSE_LIBERATION`) |

Les autres dépendances, avec leurs versions, sont dans leurs fichiers de verrou : `Gemfile.lock` (gems Ruby) et
`package-lock.json` (paquets JavaScript) ; les paquets Debian de l'image sont nommés dans le `Dockerfile`. Chacune garde
sa propre licence.

## Third-party components

Arc Seuil Community is distributed under the AGPL-3.0 licence ([LICENSE](LICENSE)). The Docker image built by the
`Dockerfile` also contains the components listed in the table above: separate programs, aggregated with Arc Seuil, each
under its own licence. The Oracle MySQL client (8.4.11) is licensed under GPL-2.0 with the Universal FOSS Exception 1.0
(text in `/opt/mysql-client/LICENSE` in the image); MariaDB Connector/C (`libmariadb3`) mainly under LGPL-2+, a few
files under other free licences, as its Debian licence file (`/usr/share/doc/libmariadb3/copyright` in the image;
installed package: `1:10.11.19-0+deb12u1`) states; Thruster under MIT; the DejaVu Sans fonts under the Bitstream Vera
licence, the DejaVu changes being in the public domain; pdf.js's standard fonts (npm package `pdfjs-dist` 6.5.438,
`standard_fonts/`, served by Arc Seuil for the PDF import preview): Foxit fonts under BSD-3-Clause, Liberation Sans under
GPL-2.0 with the font exception, version 1.07.4 (texts in `vendor/fonts/LICENSE-pdfjs-Foxit.txt` and
`vendor/fonts/LICENSE-pdfjs-Liberation.txt`); Liberation 1.07.4 sources: upstream archive
`fonts-liberation_1.07.4.orig.tar.gz` (`src/` folder), <https://deb.debian.org/debian/pool/main/f/fonts-liberation/>
(<https://github.com/liberationfonts/liberation-fonts> only publishes the 2.x versions). The other dependencies, with their versions, are in their lock
files: `Gemfile.lock` (Ruby gems) and `package-lock.json` (JavaScript packages); the image's Debian packages are named
in the `Dockerfile`. Each keeps its own licence.

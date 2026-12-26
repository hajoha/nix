# German price comparison for the Claude bot (imported by ../default.nix):
#
#   preis search <query>   billiger.de products: name, lowest price, offers
#   preis offers <url>     one product's offers (shop, price, stock) + GTIN
#   Skill preisvergleich (./skills) also covers Geizhals and idealo, which
#   block scripts (Cloudflare challenge / bot block): through the browser
#   tools, best effort.
{ pkgs, ... }:
let
  # stdlib only
  preis = pkgs.writeShellScriptBin "preis" ''
    exec ${pkgs.python3}/bin/python3 -I ${./preis.py} "$@"
  '';
in
{
  tools = [ preis ];

  installSkills = ''
    rm -rf "$sk/preisvergleich"
    cp -rL --no-preserve=mode ${./skills/preisvergleich} "$sk/preisvergleich"
  '';

  prompt = ''
    Prices in Germany (cheapest shop, Preisvergleich, "wo gibt es X am
    günstigsten", Geizhals/idealo links): the preisvergleich skill.
  '';
}

# fli (github.com/punitarani/fli, PyPI "flights", MIT): Google Flights search
# through Google's internal API (no key, no browser). Unofficial: breaks when
# Google changes the API. CLI only (`fli`, used via the fli-flights skill):
# its MCP server (`fli-mcp`, the [mcp] extra) needs fastmcp, which nixpkgs
# marks broken next to mcp 2.x, so those dependencies are left out.
# All dependencies come from nixpkgs; version bounds relaxed.
{
  lib,
  python3Packages,
  fetchPypi,
}:
python3Packages.buildPythonApplication rec {
  pname = "flights";
  version = "0.11.1";
  pyproject = true;

  src = fetchPypi {
    inherit pname version;
    hash = "sha256-L8wWkMss9VJflfdpOOFfdmITqGpjwHilkMwfdyugUBo=";
  };

  build-system = [ python3Packages.hatchling ];

  dependencies = with python3Packages; [
    babel
    curl-cffi
    httpx
    plotext
    pydantic
    python-dotenv
    ratelimit
    rich
    tenacity
    typer
  ];
  pythonRelaxDeps = true;

  # the tests query Google Flights
  doCheck = false;
  pythonImportsCheck = [
    "fli"
    "fli.cli.main"
  ];

  meta = {
    description = "Google Flights search CLI";
    homepage = "https://github.com/punitarani/fli";
    license = lib.licenses.mit;
    mainProgram = "fli";
  };
}

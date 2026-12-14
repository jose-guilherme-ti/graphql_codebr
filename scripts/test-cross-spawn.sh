#!/usr/bin/env bash
# Smoke test da correcao do cross-spawn (CVE-2026-137197)
#
# Uso:
#   ./test-cross-spawn.sh [pasta-do-repositorio]
#
# Sem argumento, roda na pasta atual. Exemplos:
#   ./test-cross-spawn.sh ~/projetos/apifindcode
#   ./test-cross-spawn.sh ~/projetos/graphql_codebr
#   ./test-cross-spawn.sh ~/projetos/Layout-React-Native
#
# O que ele faz:
#   1. Instala as dependencias a partir do lockfile, sem alterar o lockfile
#      (yarn --frozen-lockfile ou npm ci).
#   2. Confere se TODAS as copias instaladas do cross-spawn estao em versao
#      corrigida (>= 6.0.8 na linha 6, >= 7.1.1 na linha 7).
#   3. Roda um smoke test: executa um comando via cross-spawn.
#   4. Se o package.json tiver script "test", roda tambem.
#
# Sai com codigo 0 se tudo passar, 1 se algo falhar.

set -u

REPO_DIR="${1:-.}"
cd "$REPO_DIR" || { echo "Pasta nao encontrada: $REPO_DIR"; exit 1; }

echo "== Repositorio: $(pwd)"

if [ ! -f package.json ]; then
  echo "ERRO: package.json nao encontrado aqui. Rode na raiz do repositorio."
  exit 1
fi

# 1) Instalar a partir do lockfile, sem modifica-lo
if [ -f yarn.lock ] && command -v yarn >/dev/null 2>&1; then
  echo "== Instalando com yarn (frozen lockfile)..."
  yarn install --frozen-lockfile || { echo "ERRO: yarn install falhou"; exit 1; }
elif [ -f package-lock.json ]; then
  echo "== Instalando com npm ci..."
  npm ci || { echo "ERRO: npm ci falhou"; exit 1; }
elif [ -f yarn.lock ]; then
  echo "ERRO: yarn.lock existe, mas o yarn nao esta instalado."
  exit 1
else
  echo "ERRO: nenhum lockfile (yarn.lock/package-lock.json) encontrado."
  exit 1
fi

# 2) + 3) Conferir versoes instaladas e rodar smoke test
echo "== Conferindo versoes do cross-spawn e rodando smoke test..."
node <<'NODE'
const fs = require('fs');
const path = require('path');

function findCrossSpawn(dir, found) {
  let entries;
  try { entries = fs.readdirSync(dir, { withFileTypes: true }); }
  catch { return found; }
  for (const e of entries) {
    if (!e.isDirectory()) continue;
    const full = path.join(dir, e.name);
    if (e.name === 'cross-spawn') {
      const pkgPath = path.join(full, 'package.json');
      if (fs.existsSync(pkgPath)) {
        found.push({ dir: full, version: JSON.parse(fs.readFileSync(pkgPath, 'utf8')).version });
      }
    }
    if (e.name === 'node_modules' || dir.endsWith('node_modules') || e.name.startsWith('@')) {
      findCrossSpawn(full, found);
    }
  }
  return found;
}

function isPatched(v) {
  const [major, minor, patch] = v.split('.').map(Number);
  if (major === 6) return minor > 0 || patch >= 8;          // >= 6.0.8
  if (major === 7) return minor > 1 || (minor === 1 && patch >= 1); // >= 7.1.1
  return major > 7;
}

const copies = findCrossSpawn(path.join(process.cwd(), 'node_modules'), []);
if (copies.length === 0) {
  console.log('AVISO: nenhuma copia do cross-spawn instalada (pode ser dependencia opcional).');
} else {
  let ok = true;
  for (const c of copies) {
    const patched = isPatched(c.version);
    console.log(`${patched ? 'OK  ' : 'FALHA'} cross-spawn@${c.version}  (${path.relative(process.cwd(), c.dir)})`);
    if (!patched) ok = false;
  }
  if (!ok) {
    console.log('ERRO: ainda existe cross-spawn vulneravel instalado.');
    process.exit(1);
  }

  // Smoke test com a primeira copia encontrada
  const spawn = require(path.join(copies[0].dir, 'index.js'));
  const result = spawn.sync(process.execPath, ['-e', 'console.log("cross-spawn ok")'], { encoding: 'utf8' });
  if (result.status !== 0 || !result.stdout.includes('cross-spawn ok')) {
    console.log('ERRO: smoke test do cross-spawn falhou.', result.stderr || '');
    process.exit(1);
  }
  console.log('OK   smoke test: comando executado via cross-spawn');
}
NODE
[ $? -ne 0 ] && exit 1

# 4) Testes do projeto, se existirem
if node -e "process.exit(require('./package.json').scripts?.test ? 0 : 1)"; then
  echo "== Rodando npm test..."
  npm test || { echo "ERRO: npm test falhou"; exit 1; }
else
  echo "== Sem script \"test\" no package.json; smoke test foi o que deu pra rodar."
fi

echo "== Tudo certo: cross-spawn corrigido e funcionando."

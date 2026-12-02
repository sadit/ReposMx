# ReposMx

**Motor de búsqueda y minería para los repositorios institucionales académicos de México.**

ReposMx cosecha, indexa y explora la producción académica (tesis, artículos, reportes técnicos)
publicada en los repositorios institucionales de universidades y centros de investigación mexicanos
que exponen el protocolo [OAI-PMH](https://www.openarchives.org/pmh/). Sobre ese corpus construye
búsqueda por texto completo (BM25), perfiles de autores con redes de coautoría, un corpus de citas
bibliográficas para análisis de acoplamiento bibliográfico, y búsqueda profunda por párrafos dentro
de los documentos.

Está escrito en [Julia](https://julialang.org/) sobre
[`SimilaritySearch.jl`](https://github.com/sadit/SimilaritySearch.jl),
[`TextSearch.jl`](https://github.com/sadit/TextSearch.jl),
[`SimilaritySearchEngine.jl`](https://github.com/sadit/SimilaritySearchEngine.jl) y
[`RocksDB.jl`](https://github.com/JuliaDB/RocksDB.jl.git), pensado para correr localmente sin
depender de servicios externos. Los cuatro índices de texto son proyectos de
`SimilaritySearchEngine.jl`, que no está en el registro General: `Project.toml` lo toma de
GitHub (sección `[sources]`).

> **Sobre los datos:** este repositorio contiene únicamente el código. El corpus cosechado y los
> índices generados **no** se distribuyen aquí — se publicarán más adelante como artefactos
> adjuntos a un *release* de GitHub, una vez que el proceso de cosecha e indexado esté estable.

---

## Qué hace

- **Cosecha incremental** de metadatos vía OAI-PMH y descarga de los PDFs enlazados, con
  extracción de texto (`pdftotext`).
- **Indexación bilingüe (español/inglés)** de título, palabras clave, resumen y conclusiones con
  BM25, más un corpus separado de referencias bibliográficas extraídas de los PDFs.
- **Perfiles de autores**: producción por investigador, roles (autor, asesor, director), y red de
  coautoría.
- **Acoplamiento bibliográfico**: qué autores citan las mismas fuentes, para sugerir
  investigadores afines.
- **Búsqueda profunda por párrafos** dentro de un documento específico.
- **Persistencia embebida, sin servidor de base de datos externo**: los documentos se guardan
  en el proyecto `docs_content` de `SimilaritySearchEngine.jl`, junto con su índice. Autores,
  citas, tópicos y estadísticas van en un RocksDB propio, cada uno en su *column family*, con
  operaciones de conjuntos por prefijo (los documentos o autores de un tema, intersectados con un
  repositorio). El filtro por repositorio busca solo en la partición de ese repositorio. Los
  filtros por tipo, palabra clave y rango de años se aplican sobre los candidatos que recupera
  BM25.
- **Dos formas de usarlo**: servidor web con API REST (y el demo de `web/`), o como librería de Julia.

---

## Requisitos

- Julia 1.10 o superior (probado en 1.12).
- `pdftotext` (parte de `poppler-utils`) para la extracción de texto de PDFs.

## Instalación

Clona el repositorio e instala las dependencias:

```bash
git clone https://github.com/sadit/ReposMx.git
cd ReposMx
julia --project=. -e 'using Pkg; Pkg.instantiate()'
```

ReposMx es una librería de Julia: ya no tiene línea de comandos ni shell interactiva (se quitaron el
2026-12-02; los pasos se corren con una llamada de Julia, abajo). Todos los ejemplos usan
`julia --project=. -e '...'` desde la raíz del repositorio; los datos van a `data/` (o a las carpetas de
`REPOSMX_DATA_DIR`, `REPOSMX_INDEX_DIR`, `REPOSMX_CATALOGS_DIR`; el catálogo `repos.json` puede ser otro con
`REPOSMX_REPOS_FILE`, y los ajustes de autores otro con `REPOSMX_AUTHOR_OVERRIDES`).

---

## Mini manual

### 1. Preparar los datos

El ciclo de vida completo, repositorio por repositorio (usa las claves de `repos.json`, por
ejemplo `cimat`, `cicese`, `unam-iztacala`). Sin `repos`, cada paso opera sobre todo el catálogo.
Las llamadas que reemplazan a los antiguos subcomandos:

| Antes | Ahora (`julia --project=. -e 'using ReposMx; …'`) |
| :--- | :--- |
| `fetch-catalogs` | `fetch_cti_catalogs()` (una vez) |
| `harvest [repos]` | `harvest_all(repos=["cimat"])` (incremental) |
| `download [repos]` | `download_all_files(repos=["cimat"])` |
| `parse [repos]` | `parse_all_documents(repos=["cimat"])` |
| `build-corpus [repos]` | `build_all_corpus(repos=["cimat"])` |
| `index [repos] [--reuse-authors]` | `build_search_index(repos=["cimat"], reuse_authors=true)` |
| `consolidate-authors [repos]` | `rebuild_authors_index(repos=["cimat"])` (tras editar `author_overrides.toml`) |
| `reindex-refs [repos]` | `reindex_references(repos=["cimat"])` |
| `export-units [repos] [--force]` | `ReposMx.Dense.export_units(repos=["cimat"], force=true)` (devuelve el resumen) |
| `update-db` | `harvest_all(); download_all_files(); parse_all_documents()` |
| `prepare-index` | `build_all_corpus(); build_search_index()` |
| `update-all` | los dos anteriores, en ese orden |
| `serve --port N` | `start_server(port=8000)` |
| `status` | `ReposMx.Storage.get_repo_stats()` (cobertura por repositorio) |

Por ejemplo, una actualización completa de dos repositorios:

```bash
julia --project=. -t auto -e 'using ReposMx; r = ["cimat", "cicese"];
  harvest_all(repos=r); download_all_files(repos=r); parse_all_documents(repos=r);
  build_all_corpus(repos=r); build_search_index(repos=r)'
```

### 2. Consultar el estado y buscar

```julia
using ReposMx
ReposMx.Storage.get_repo_stats()               # cobertura por repositorio: registros, PDFs, documentos en corpus

engine = SearchEngine()                        # abre los índices en memoria
get_detailed_statistics(engine)                # estadísticas globales (repo="cimat" para uno)
res = query_index(engine, "redes neuronales"; top=10, include_wiki=true)
search_authors(engine, "garcia")
close(engine)
```

### 3. Servidor web y API

```bash
julia --project=. -t auto -e 'using ReposMx; start_server(port=8000)'
```

Abre `http://localhost:8000` para la interfaz web (búsqueda, autores, citas, estadísticas y una
consola en el navegador que replica los comandos de la antigua shell). El demo actual, con búsqueda
densa y respuestas redactadas, es el de `web/` (`web/serve.sh`; ver `docs/plan-rag-web.md`).

Endpoints principales del API REST:

```
GET /api/search?q=...&repo=...&doc_type=...&top=10
GET /api/authors?q=...&top=10
GET /api/authors/topic?q=...&top=10
GET /api/authors/similar?q=...&top=10
GET /api/references?q=...&repo=...&top=10
GET /api/document/references?doc_idx=123
GET /api/document/paragraphs?doc_idx=123&q=...
GET /api/info?repo=...
GET /api/stats
```

### 4. Como librería de Julia

```julia
using ReposMx

db = open_database()

doc = get_document(db, "cimat", "1008/100")
tema_docs = get_topic_docs(db, "matematica educativa"; limit=10)
auth_docs = get_author_documents(db, "Alfinio Flores")
refs = get_document_references(db, "cimat", "1008/100")

close_database(db)
```

---

## Estructura del proyecto

```
ReposMx/
├── src/
│   ├── ReposMx.jl        # Módulo raíz
│   ├── Config.jl         # Rutas y catálogo de repositorios
│   ├── OAI.jl             # Cosechador OAI-PMH
│   ├── Downloader.jl      # Descarga de PDFs
│   ├── Parser.jl          # Extracción de texto
│   ├── Corpus.jl          # Construcción de sub-corpus (documentos, autores, citas)
│   ├── TextModel.jl       # Perfil de texto: base en español, reajustado al corpus
│   ├── EngineIndex.jl     # Los 4 índices de texto como proyectos de SimilaritySearchEngine
│   ├── Indexing.jl        # Construcción de los índices y de la base RocksDB
│   ├── DB.jl              # Persistencia embebida (RocksDB)
│   ├── Search.jl          # Motor de búsqueda
│   ├── Wikipedia.jl       # Tarjetas de contexto (ES/EN)
│   └── Server.jl          # Servidor HTTP y API
├── web/                  # El demo (ReposMxWeb): búsqueda densa y respuestas redactadas
├── assets/               # Frontend de la interfaz web
├── repos.json             # Catálogo de repositorios institucionales (OAI-PMH endpoints)
└── data/                  # Corpus e índices generados localmente (no se distribuye en git)
```

## Licencia

[MIT](LICENSE) — Copyright (c) 2024-2026 Eric S. Tellez.

# arXiv-scripts
Scripts to download source from arXiv and compile into PDF

Usage: arxiv tag

Examples of tag: 1710.09829, cs/0106019 as in arXiv:1710.09829 and arXiv:cs/0106019

## Raku usage

```sh
./arxiv.raku <tag>
# or
raku arxiv.raku <tag>
```

Examples:

```sh
./arxiv.raku 1710.09829
./arxiv.raku cs/0106019
```

## Raku dependencies

- `HTTP::UserAgent`
- `IO::Socket::SSL` (required by `HTTP::UserAgent` for HTTPS)

Install with `zef`:

```sh
zef install HTTP::UserAgent IO::Socket::SSL
```

On macOS with OpenSSL installed under a custom prefix (for example `/usr/local/opt/openssl`), set `OPENSSL_PREFIX` when installing `IO::Socket::SSL`:

```sh
OPENSSL_PREFIX=/usr/local/opt/openssl zef install IO::Socket::SSL
```


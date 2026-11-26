#!/usr/bin/env raku

use HTTP::UserAgent;

sub run-captured(*@args) {
    my $proc = run @args, :out, :err, :merge, :enc<utf8-c8>;
    my $output = $proc.out.slurp;
    ($proc.exitcode, $output)
}

sub extract-tar($archive) {
    my ($exitcode, $output) = run-captured('tar', 'xf', $archive);
    die "Failed to extract $archive\n$output" unless $exitcode == 0;
    unlink $archive or die "Failed to remove $archive\n";
}

sub MAIN($tag) {
    mkdir $tag unless $tag.IO.d;
    chdir $tag or die "Failed to enter $tag\n";

    # Source
    my $response = HTTP::UserAgent.new.get('https://arxiv.org/src/' ~ $tag, :bin);
    say $response.status-line;
    die "Failed\n" unless $response.is-success;

    my $filename = $tag.IO.basename.Str;
    my $disposition = ~($response.field('Content-Disposition') // '');
    if $disposition ~~ / 'filename=' \s* '"' (<-[\"]>+) '"' / {
        $filename = ~$0;
    } elsif $disposition ~~ / 'filename=' \s* (<-[\s;]>+) / {
        $filename = ~$0;
    }
    $filename = $filename.IO.basename.Str;
    unless $filename.IO.extension {
        my $content-type = $response.content-type.lc;
        given $content-type {
            when /'pdf'/ { $filename ~= '.pdf' }
            when /'gzip' | 'x-gzip'/ { $filename ~= '.gz' }
            when /'tar'/ { $filename ~= '.tar' }
            default {
                die "Could not determine the downloaded source type\n";
            }
        }
    }
    my $content = $response.content // Blob.new;
    if $content ~~ Blob {
        $filename.IO.spurt($content, :bin);
    } else {
        $filename.IO.spurt($content);
    }

    given $filename.IO.extension.lc {
        when 'pdf' { # 2312.10426
            run 'open', $filename;
            exit;
        }
        when 'gz' {
            my ($gzip-exitcode, $gzip-output) =
                    run-captured('gzip', '-Nl', $filename);
            die "Failed to inspect $filename\n$gzip-output"
                    unless $gzip-exitcode == 0;
            my @gzip-lines = $gzip-output.lines;
            die "Could not determine the decompressed filename for $filename\n"
                    unless @gzip-lines.elems > 1;
            my @gzip-fields = @gzip-lines[1].words;
            die "Could not determine the decompressed filename for $filename\n"
                    unless @gzip-fields.elems >= 4;
            my $original = @gzip-fields[3];
            my ($gunzip-exitcode, $gunzip-output) =
                    run-captured('gunzip', '-Nf', $filename);
            die "Failed to decompress $filename\n$gunzip-output"
                    unless $gunzip-exitcode == 0;
            given $original.IO.extension {
                when 'ps' { # cs/0003065
                    run 'open', $original;
                    exit;
                }
                when 'html' { # cs/0001003
                    run 'open', $original;
                    exit;
                }
                when 'tar' {
                    extract-tar($original);
                    succeed;
                }
                when 'tex' {
                    succeed;
                }
                default { die "Unknown decompressed extension: $_\n" }
            }
        }
        when 'tar' {
            extract-tar($filename);
            succeed;
        }
        default { die "Unknown source extension: $_\n" }
    }

    my @files = dir(test => /\.tex$/);
    my SetHash $included = SetHash.new;
    for @files -> $f {
        for $f.lines(:enc<utf8-c8>) -> $line {
            if $line ~~ / "\\"[input|include] [\s+|\{] \s* (<[\w\.\-]>+) / {
                my $name = ~$0;
                $name ~= '.tex' unless $name.ends-with('.tex');
                $included.set($name);
            }
        }
    }
    my @candidates = @files.grep({ $_.basename !(elem) $included });
    @candidates = @files unless @candidates;

    for @candidates -> $file { # LaTeX
       if $file.comb('\\documentclass', 1, :enc<utf8-c8>) { # cs/0301032
           my $pdf = $file.IO.extension('pdf');
           if $pdf.e {
               unlink $pdf or die "Failed to remove stale $pdf\n";
           }
           my $texliveonfly = run-captured('texliveonfly', '-c', 'latex-rs', $file); # 2106.04826
           my $output = $texliveonfly[1];
           my @args = '-output-format=pdf', '-halt-on-error',
                      '-interaction=nonstopmode', $file;
           if $output.comb('UnicodeDecodeError', 1) { # cs/0509027
               @args = '-output-format=pdf', '-halt-on-error',
                       '-interaction=nonstopmode', '\\UseRawInputEncoding',
                       '\\input', $file;
           }
           my ($latex-exitcode, $latex-output) =
                   run-captured('latex-rs', |@args); # cs/0509027
           my $compile-ok = $latex-exitcode == 0 &&
                            !$latex-output.comb('Fatal', 1);
           my $bib-ran = False;
           my $bcf = $file.IO.extension('bcf');
           my $aux = $file.IO.extension('aux');
           if $compile-ok && $bcf.e {
               my $biber = run-captured('biber', $bcf);
               $bib-ran = $biber[0] == 0;
               $compile-ok = False unless $bib-ran;
           } elsif $compile-ok && $aux.e && dir(test => /\.bib$/).elems {
               my $bibtex = run-captured('bibtex', $aux);
               $bib-ran = $bibtex[0] == 0;
               $compile-ok = False unless $bib-ran;
           }
           my $needs-rerun = $bib-ran ||
                             $latex-output.comb('Rerun', 1);
           my $passes = 1;
           while $compile-ok && $passes < 3 && $needs-rerun {
               ($latex-exitcode, $latex-output) =
                       run-captured('latex-rs', |@args);
               $compile-ok = $latex-exitcode == 0 &&
                             !$latex-output.comb('Fatal', 1);
               $passes++;
               $needs-rerun = $latex-output.comb('Rerun', 1);
           }
           if $compile-ok && $pdf.e {
               run 'open', $pdf;
               exit;
           }
       };
    }
    for @candidates -> $file { # Plain TeX
           my $pdf = $file.IO.extension('pdf');
           if $pdf.e {
               unlink $pdf or die "Failed to remove stale $pdf\n";
           }
           my @args = '-output-format=pdf', '-halt-on-error',
                      '-interaction=nonstopmode', $file;
           my ($exitcode, $output) =
                   run-captured('tex-rs', |@args); # math/9201303
           next if $exitcode != 0 || $output.comb('Fatal', 1) || !$pdf.e;
           run 'open', $pdf;
           exit;
    }
    say 'No TeX Found'; # TODO: cs/0003064, cs/0408036
}


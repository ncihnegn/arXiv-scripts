#!/usr/bin/env raku

use HTTP::Tiny;

sub MAIN($tag) {
    mkdir $tag;
    chdir $tag;

    # Source
    my $response = HTTP::Tiny.new.get: 'https://arxiv.org/src/' ~$tag;
    say "$response<status> $response<reason>";
    die "Failed\n" unless $response<success>;

    my $filename = ($response<headers><content-disposition> ~~ /\".*\"/) .Str;
    $filename ~~ tr/"//;
    $filename.IO.spurt($response<content>, :bin);

    given $filename.IO.extension {
        when 'pdf' { # 2312.10426
            run 'open', $filename;
            exit;
        }
        when 'gz' {
            my $gzip = run 'gzip', '-Nl', $filename, :out;
            # my $tail = run 'tail', '-n1', :in($gzip.out), :out;
            # my $cut = run 'cut', '-w', '-f5', :in($tail.out), :out;
            # my $original = $cut.out;
            my $original = split(' ', $gzip.out.lines()[1], :skip-empty).[3];
            run 'gunzip', '-Nf', $filename;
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
                    run 'tar', 'xf', $original;
                    unlink $original;
                    succeed;
                }
                when 'tex' {
                    succeed;
                }
                default { say "Unknown 2nd extension: $_" }
            }
        }
        default { say "Unknown 1st extension: $_", }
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
           my $proc = run 'texliveonfly', $file, :out, :err, :merge, :enc<utf8-c8>; # 2106.04826
           my $output = $proc.out.slurp;
           $proc.exitcode;
           my @args = '-output-format=pdf', '-interaction=nonstopmode', $file;
           if $output.comb('UnicodeDecodeError', 1) { # cs/0509027
               @args = '-interaction=nonstopmode', '\\UseRawInputEncoding',
                       '\\input', $file;
           }
           $proc = run 'latex-rs', @args, :out, :enc<utf8-c8>; # cs/0509027
           $output = $proc.out.slurp;
           $proc.exitcode;
           if dir(test => /\.bib$/).elems {
               $proc = run 'bibtex', $file.IO.extension('aux'), :out, :err, :merge;
               $proc.out.slurp;
               $proc.exitcode;
           }
           repeat {
               $proc = run 'latex-rs', @args, :out, :enc<utf8-c8>;
               $output = $proc.out.slurp;
               $proc.exitcode;
           } while $output.comb('Rerun', 1);
           if $file.IO.extension('pdf').e {
               run 'open', $file.IO.extension: 'pdf';
               exit;
           }
       };
    }
    for @candidates -> $file { # Plain TeX
           my @args = '-output-format=pdf', '-interaction=nonstopmode', $file;
           my $proc = run 'tex-rs', @args, :out, :err, :merge, :enc<utf8-c8>; # math/9201303
           my $output = $proc.out.slurp;
           $proc.exitcode;
           next if $proc.exitcode != 0 || $output.comb('Fatal', 1) || !$file.IO.extension('pdf').e;
           run 'open', $file.IO.extension: 'pdf';
           exit;
    }
    say 'No TeX Found'; # TODO: cs/0003064, cs/0408036
}


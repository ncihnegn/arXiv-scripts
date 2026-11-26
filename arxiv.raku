#!/usr/bin/env raku

use HTTP::UserAgent;

constant @TEX-ARGS = <-output-format=pdf -halt-on-error -interaction=nonstopmode>;
constant MAX-PASSES = 3;

sub run-captured(*@args --> List) {
    my $proc = run @args, :out, :err, :merge, :enc<utf8-c8>;
    my $output = $proc.out.slurp(:close);
    ($proc.exitcode == 0, $output)
}

sub run-tex(Str:D $engine, *@args --> List) {
    my ($ok, $output) = run-captured($engine, |@args);
    ($ok && !$output.contains('Fatal'), $output)
}

sub open-and-exit(IO::Path:D $file) {
    run 'open', $file;
    exit;
}

sub extract-tar(IO::Path:D $archive) {
    my ($ok, $output) = run-captured('tar', 'xf', $archive);
    die "Failed to extract $archive\n$output" unless $ok;
    $archive.unlink or die "Failed to remove $archive\n";
}

sub download-source(Str:D $tag --> IO::Path:D) {
    my $response = HTTP::UserAgent.new.get("https://arxiv.org/src/$tag", :bin);
    say $response.status-line;
    die "Failed\n" unless $response.is-success;

    my $disposition = ~($response.field('Content-Disposition') // '');
    my $name = $disposition ~~ / 'filename=' \s* [ '"' $<name>=<-[\"]>+ '"' || $<name>=<-[\s;"]>+ ] /
        ?? ~$<name>
        !! $tag;
    my $file = $name.IO.basename.IO;

    unless $file.extension {
        my $ext = do given $response.content-type.lc {
            when /'pdf'/             { 'pdf' }
            when /'gzip' | 'x-gzip'/ { 'gz' }
            when /'tar'/             { 'tar' }
            default                  { die "Could not determine the downloaded source type\n" }
        };
        $file = "$file.$ext".IO;
    }

    my $content = $response.content // Blob.new;
    $content ~~ Blob ?? $file.spurt($content, :bin) !! $file.spurt($content);
    $file
}

sub unpack-gzip(IO::Path:D $file) {
    my ($inspect-ok, $inspect-output) = run-captured('gzip', '-Nl', $file);
    die "Failed to inspect $file\n$inspect-output" unless $inspect-ok;

    my $original = ($inspect-output.lines[1] // '').words[3]
        // die "Could not determine the decompressed filename for $file\n";
    my $decompressed = $original.IO;

    my ($gunzip-ok, $gunzip-output) = run-captured('gunzip', '-Nf', $file);
    die "Failed to decompress $file\n$gunzip-output" unless $gunzip-ok;

    given $decompressed.extension.lc {
        when 'ps' | 'html' { open-and-exit($decompressed) } # cs/0003065, cs/0001003
        when 'tar'         { extract-tar($decompressed) }
        when 'tex'         { }
        default            { die "Unknown decompressed extension: $_\n" }
    }
}

sub unpack-source(IO::Path:D $file) {
    given $file.extension.lc {
        when 'pdf' { open-and-exit($file) } # 2312.10426
        when 'gz'  { unpack-gzip($file) }
        when 'tar' { extract-tar($file) }
        default    { die "Unknown source extension: $_\n" }
    }
}

sub find-tex-candidates(--> List) {
    my @files = dir(test => /\.tex$/);
    my $included = set gather for @files -> $file {
        for $file.lines(:enc<utf8-c8>) -> $line {
            for $line.match(/ '\\' [input | include] [\s+ | '{'] \s* (<[\w.\-]>+) /, :g) -> $match {
                my $name = ~$match[0];
                take $name.ends-with('.tex') ?? $name !! "$name.tex";
            }
        }
    }
    @files.grep({ .basename !(elem) $included }).List || @files
}

sub is-latex-document(IO::Path:D $file --> Bool) {
    my $fh = $file.open(:enc<utf8-c8>);
    LEAVE .close with $fh;
    so $fh.lines.first(*.contains('\\documentclass'))
}

sub prepare-pdf(IO::Path:D $tex --> IO::Path:D) {
    my $pdf = $tex.extension('pdf');
    $pdf.unlink or die "Failed to remove stale $pdf\n" if $pdf.e;
    $pdf
}

sub compile-latex(IO::Path:D $file --> IO::Path) {
    my $pdf = prepare-pdf($file);

    my ($, $fly-output) = run-captured('texliveonfly', '-c', 'latex-rs', $file); # 2106.04826
    my @args = |@TEX-ARGS, |(
        $fly-output.contains('UnicodeDecodeError') # cs/0509027
            ?? ('\\UseRawInputEncoding', '\\input', $file)
            !! ($file,)
    );

    my ($ok, $output) = run-tex('latex-rs', |@args); # cs/0509027
    return Nil unless $ok;

    my $bcf = $file.extension('bcf');
    my $aux = $file.extension('aux');
    my $bib-ran = False;
    if $bcf.e {
        ($bib-ran, $) = run-captured('biber', $bcf);
        return Nil unless $bib-ran;
    } elsif $aux.e && dir(test => /\.bib$/) {
        ($bib-ran, $) = run-captured('bibtex', $aux);
        return Nil unless $bib-ran;
    }

    my $needs-rerun = $bib-ran || $output.contains('Rerun');
    for 2 .. MAX-PASSES {
        last unless $needs-rerun;
        ($ok, $output) = run-tex('latex-rs', |@args);
        return Nil unless $ok;
        $needs-rerun = $output.contains('Rerun');
    }

    $pdf.e ?? $pdf !! Nil
}

sub compile-plain-tex(IO::Path:D $file --> IO::Path) {
    my $pdf = prepare-pdf($file);
    my ($ok, $) = run-tex('tex-rs', |@TEX-ARGS, $file); # math/9201303
    $ok && $pdf.e ?? $pdf !! Nil
}

sub MAIN(Str:D $tag) {
    my $dir = $tag.IO;
    $dir.mkdir or die "Failed to create $tag\n" unless $dir.d;
    chdir $dir or die "Failed to enter $tag\n";

    unpack-source(download-source($tag));

    my @candidates = find-tex-candidates();

    for @candidates.grep(&is-latex-document) -> $file { # LaTeX, cs/0301032
        open-and-exit($_) with compile-latex($file);
    }
    for @candidates -> $file { # Plain TeX, math/9201303
        open-and-exit($_) with compile-plain-tex($file);
    }

    say 'No TeX Found'; # TODO: cs/0003064, cs/0408036
}

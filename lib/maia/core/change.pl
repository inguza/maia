#!/usr/bin/env perl
#
# Copyright (c) 2025-2026 Ola Lundqvist <ola@inguza.com>
#
# Licensed under the GNU General Public License v3.0.
# See LICENSE-GPLv3.txt for the full license text.
# Commercial licensing is available separately.
#
use strict;
use warnings;
use JSON::PP;
use Getopt::Long;
# Use the common.pm in the same directory
use FindBin qw($Bin);
use lib $Bin;
use common;

# Parse options
my $loglevel;
GetOptions(
    'loglevel|l=s' => \$loglevel
    ) or die_log "Invalid options\n";

# Set TERM_LOGLEVEL (default NOTICE)
$ENV{TERM_LOGLEVEL} = $loglevel
    ? uc $loglevel
    : ($ENV{TERM_LOGLEVEL} // 'NOTICE');

# Expect at 5 positional args
my $argc = scalar @ARGV;
if ($argc != 5) {
    print "#arguments: $argc\n";
    die_log "Usage: $0 [--loglevel LEVEL] <source-file> <target-file> <change-json-file> <fallback-txt-description-file> <ws-root>";
}

# We expect first positional argument to be command: parse or process
my $filename = shift @ARGV;
my $targetfile = shift @ARGV;
my $changefile = shift @ARGV;
my $txtfile = shift @ARGV;

my $ws_root = shift @ARGV;
my $sourcefile = "$ws_root/$filename";

# TODO: Consider stripping \r\n. But first we need to test to see how the LLM behaves.
my $source = &read_file("$sourcefile");
my $change = &read_json_file("$changefile");

# We use a global variable here, not the nicest but it works well enough
# for this small tool.
my $error = "";
my $content = &change_file($source, $change);
print $error;
&write_file($targetfile, $content);

exit 0;

###############################################################
################# Help Functions ##############################
###############################################################

sub build_pattern {
    my ($old) = @_;
    my @parts;
    for my $char (split //, $old) {
	if ($char eq "\\") {
	    push @parts, '\\\\{1,2}';
	} else {
	    push @parts, quotemeta($char);
	}
    }
    return join('', @parts);
}

sub build_old_new_backslashed_pattern {
    my ($old, $new) = @_;
    my $pattern;
    if ($old =~ /\\\\/) {
	$new =~ s/\\\\/\\/g;
	$old =~ s/\\\\/\\/g;
	$pattern = &build_pattern($old);
    }
    return ($pattern, $old, $new);
}

sub build_relaxed_existing_pattern {
    my ($old, $backslash_variant) = @_;

    # TODO, handle \r\n
    my @lines = split(/\n/, $old, -1);
    return undef if !@lines;

    my @parts;
    for my $line (@lines) {
	$line =~ s/^[ \t]+//;
        $line =~ s/[ \t]+$//;
        my $escaped = $backslash_variant
            ? &build_pattern($line)
            : quotemeta($line);
        push @parts, '^[ \t]*' . $escaped . '[ \t]*$';
    }

    return join('\\n', @parts);
}

sub count_trailing_newlines {
    my ($text) = @_;
    my $count = 0;
    while ($text =~ s/(?:\r\n|\n)\z//) {
        $count++;
    }
    return $count;
}

sub change_file {
    my ($content, $change) = @_;
    
    if (ref($change) ne 'ARRAY') {
	$error = "No changes provided.\n";
	return;
    }

    # The LLM may include a trailing newline in the 'old' text even when the
    # actual file does not end with a newline. Therefore we count the number of
    # newlines and add one synthetic one before the matching. After we check if
    # we should strip it.
    my $nnl = count_trailing_newlines($content);
    my $snnl = 0;
    if ($nnl == 0) {
        $content .= "\n";
        $snnl = 1;
    }

    my $sep = "";
    my $i = 0;
    for my $item (@$change) {
	$i++;
	if (ref($item) ne 'HASH') {
	    $error = "Change $i is not a change. Aborting.\n";
	    last;
	}
	# A little bit of backwards compatibility for the usage of the old names
	# to be removed eventually.
	my $keyexisting = "existing";
	my $keyreplacement = "replacement";
	if (exists $item->{'old'}) {
	    $keyexisting = "old";
	    $keyreplacement = "new";
	}
	for my $key ("$keyexisting", "$keyreplacement") {
	    if (!exists $item->{$key}) {
		$error = "Change $i is missing '$key'. Aborting.\n";
		last;
	    }
	}
        my $old = $item->{"$keyexisting"};
	if ("$old" eq "") {
	    $error = "Change $i has an empty string to remove. Aborting.\n";
	    last;
	}
        my $new = $item->{"$keyreplacement"};
	if (!defined $new) {
	    $error = "Change $i has undefined replacement text. Aborting.\n";
	    last;
	}

	# Find the old text and substitute, preferring the exact literal match.
	my $pos = index($content, $old);
	my $match = 0;
	if ($pos >= 0) {
	    substr($content, $pos, length($old)) = $new;
	    $match = 1;
	} else {
	    # Preserve literal replacement behavior when an exact match exists.
	    # Otherwise try backslash-normalized candidates before relaxed indentation.
	    for my $case (qw(backslash backslash_relaxed relaxed)) {
		my $tmpold = $old;
		my $tmpnew = $new;
		my $pattern;
		if ($case eq "backslash") {
		    ($pattern, $tmpold, $tmpnew) =
			&build_old_new_backslashed_pattern($tmpold, $tmpnew);
		} elsif ($case eq "backslash_relaxed") {
		    ($pattern, $tmpold, $tmpnew) =
			&build_old_new_backslashed_pattern($tmpold, $tmpnew);
		    if (defined $pattern) {
			$pattern = &build_relaxed_existing_pattern($tmpold, 1);
		    }
		} elsif ($case eq "relaxed") {
		    $pattern = &build_relaxed_existing_pattern($tmpold, 0);
		}
		if (defined $pattern && $content =~ s/$pattern/$tmpnew/sm) {
		    $match = 1;
		    last;
		}
	    }
	}
	if (! $match) {
	    $error .= "Change $i: Existing text not found. Skipping.\n";
	    # Provide diagnostics
	    open TF, ">>$txtfile";
	    print TF "Change $i. Could not find the exact existing text. Please replace the following text manually:\n";
	    print TF "---- Existing text to replace ----\n";
	    print TF "$old";
	    printf TF "\n" if ($old !~ /\n$/);
	    print TF "---- End ----\n";
	    print TF "\n";
	    print TF "---- Replacement text ----\n";
	    print TF "$new";
	    printf TF "\n" if ($new !~ /\n$/);
	    print TF "---- End ----\n";
	    close(TF);
	}
    }

    if ($snnl) {
        my $rnl = count_trailing_newlines($content);
        if ($rnl > 0 && $rnl <= $nnl + $snnl) {
            $content =~ s/(?:\r\n|\n)\z//;
        }
    }

    return $content;
}

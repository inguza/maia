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
use Encode qw(encode_utf8);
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
    return quotemeta(encode_utf8($old));
}

# Decode the two escape sequences that commonly appear doubled in proposed text:
# \\ becomes a backslash and \t becomes a tab. Scan once so decoded output is
# not interpreted again; all other characters are copied unchanged.
sub normalize_backslash_escapes {
    my ($text) = @_;
    my $normalized = '';
    my $changed = 0;
    my $pos = 0;

    while ($pos < length($text)) {
	my $pair = substr($text, $pos, 2);
	if ($pair eq "\\\\") {
	    $normalized .= "\\";
	    $pos += 2;
	    $changed = 1;
	} elsif ($pair eq "\\t") {
	    $normalized .= "\t";
	    $pos += 2;
	    $changed = 1;
	} else {
	    $normalized .= substr($text, $pos, 1);
	    $pos++;
	}
    }
    return ($normalized, $changed);
}

sub normalize_old_new_backslashes {
    my ($old, $new) = @_;
    my ($normalized_old, $changed) = &normalize_backslash_escapes($old);
    return (0, $old, $new) if !$changed;
    my ($normalized_new) = &normalize_backslash_escapes($new);
    return (1, $normalized_old, $normalized_new);
}

# Return byte spellings that the relaxed matcher treats as the same code point.
# Keeping these as alternatives lets the matcher operate directly on file bytes.
sub unicode_match_variants {
    my ($codepoint) = @_;
    my %variants;

    $variants{encode_utf8(chr($codepoint))} = 1;
    if ($codepoint <= 0xFFFF) {
	$variants{pack('n', $codepoint)} = 1;
	$variants{pack('C', $codepoint)} = 1 if $codepoint <= 0xFF;
    }

    my $hex = sprintf($codepoint > 0xFFFF ? '%06X' : '%04X', $codepoint);
    my @hex_variants = ('');
    for my $digit (split //, $hex) {
	if ($digit =~ /[A-F]/) {
	    @hex_variants = map { ($_ . $digit), ($_ . lc($digit)) } @hex_variants;
	} else {
	    @hex_variants = map { $_ . $digit } @hex_variants;
	}
    }
    for my $hex_variant (@hex_variants) {
	$variants{'\\x' . $hex_variant} = 1;
	$variants{'\\X' . $hex_variant} = 1;
	$variants{'U+' . $hex_variant} = 1;
	$variants{'u+' . $hex_variant} = 1;
    }

    return [sort { length($b) <=> length($a) || $a cmp $b } keys %variants];
}

# Split one proposed old-text line into matcher tokens. Tokenization is needed
# because ordinary bytes must match literally, Unicode characters can have
# alternate byte/escape spellings, and boundary whitespace is allowed to vary.
# Each token is either a list of acceptable byte strings or a space-token hash.
sub build_relaxed_line_tokens {
    my ($line) = @_;
    # Boundary whitespace is represented by explicit variable-space tokens.
    $line =~ s/^[ \t]+//;
    $line =~ s/[ \t]+$//;
    my @tokens = (
	{ type => 'start_space' },
    );
    my $pos = 0;

    # Walk the proposed line so escape spellings become Unicode tokens before
    # the ordinary character-by-character literal tokenization.
    while ($pos < length($line)) {
	my $rest = substr($line, $pos);
	if ($rest =~ /\A\\[xX]([0-9A-Fa-f]{4,6})(?![0-9A-Fa-f])/) {
	    my $codepoint = hex($1);
	    my $token_length = length($&);
	    if ($codepoint <= 0x10FFFF &&
		($codepoint < 0xD800 || $codepoint > 0xDFFF)) {
		push @tokens, &unicode_match_variants($codepoint);
		$pos += $token_length;
		next;
	    }
	} elsif ($rest =~ /\A[Uu]\+([0-9A-Fa-f]{4,6})(?![0-9A-Fa-f])/) {
	    my $codepoint = hex($1);
	    my $token_length = length($&);
	    if ($codepoint <= 0x10FFFF &&
		($codepoint < 0xD800 || $codepoint > 0xDFFF)) {
		push @tokens, &unicode_match_variants($codepoint);
		$pos += $token_length;
		next;
	    }
	}

	my $char = substr($line, $pos, 1);
	my $codepoint = ord($char);
	if ($codepoint > 0x7F) {
	    push @tokens, &unicode_match_variants($codepoint);
	} else {
	    push @tokens, [encode_utf8($char)];
	}
	$pos++;
    }

    push @tokens, { type => 'end_space' };
    return \@tokens;
}

# Match tokens against one content line, returning the end byte offset on success.
# An undef return means the remaining tokens do not match from this content position.
# Unicode tokens may have several spellings, and space tokens may consume
# several lengths, so the matcher must backtrack when a later token cannot match.
# Use an explicit stack instead of Perl recursion: ordinary long lines can have
# hundreds or thousands of tokens and should not trigger Perl's deep-recursion warning.
# Memoizing failed token/offset pairs avoids repeating unsuccessful searches.
sub match_relaxed_tokens {
    my ($content, $pos, $line_end, $tokens, $token_index, $failed) = @_;
    my @stack = ({
	token_index => $token_index,
	pos => $pos,
	initialized => 0,
    });

    while (@stack) {
	my $frame = $stack[-1];
	my $current_index = $frame->{token_index};
	my $current_pos = $frame->{pos};
	return $current_pos if $current_index >= @$tokens;

	my $key = "$current_index:$current_pos";
	if ($failed->{$key}) {
	    pop @stack;
	    next;
	}

	if (!$frame->{initialized}) {
	    my $token = $tokens->[$current_index];
	    my @candidates;
	    if (ref($token) eq 'HASH') {
		my $token_type = $token->{type};
		if ($token_type ne 'start_space' && $token_type ne 'end_space') {
		    $failed->{$key} = 1;
		    pop @stack;
		    next;
		}

		# Boundary whitespace is variable. Try the longest span first,
		# then back off if later tokens need fewer spaces or tabs.
		my $space_end = $current_pos;
		while ($space_end < $line_end &&
		       substr($content, $space_end, 1) =~ /[ \t]/) {
		    $space_end++;
		}
		@candidates = reverse $current_pos .. $space_end;
	    } else {
		# Literal and Unicode tokens provide ordered acceptable byte spellings.
		# Preserve that order while exploring alternatives and backtracking.
		for my $variant (@$token) {
		    my $variant_length = length($variant);
		    next if $current_pos + $variant_length > $line_end;
		    next if substr($content, $current_pos, $variant_length) ne $variant;
		    push @candidates, $current_pos + $variant_length;
		}
	    }
	    $frame->{candidates} = \@candidates;
	    $frame->{next_candidate} = 0;
	    $frame->{initialized} = 1;
	}

	if ($frame->{next_candidate} >= @{$frame->{candidates}}) {
	    $failed->{$key} = 1;
	    pop @stack;
	    next;
	}

	my $candidate_pos = $frame->{candidates}->[$frame->{next_candidate}++];
	my $next_key = ($current_index + 1) . ":$candidate_pos";
	next if $failed->{$next_key};
	push @stack, {
	    token_index => $current_index + 1,
	    pos => $candidate_pos,
	    initialized => 0,
	};
    }
    return undef;
}

# Match one old-text line against a content line. The first and final old-text
# lines may be fragments of their content lines; lines between them must match
# completely so the newline structure remains unambiguous.
sub match_relaxed_line {
    my ($content, $line_start, $line_end, $tokens,
	$allow_partial_start, $require_line_end) = @_;
    my $candidate_start = $line_start;
    while ($candidate_start <= $line_end) {
	my %failed;
	my $pos = &match_relaxed_tokens(
	    $content, $candidate_start, $line_end, $tokens, 0, \%failed);
	if (defined $pos && (!$require_line_end || $pos == $line_end)) {
	    return ($candidate_start, $pos);
	}
	last if !$allow_partial_start;
	$candidate_start++;
    }
    return;
}

# Search the original byte content for the replaced (old) text with relaxed
# indentation and Unicode spelling. Boundary spaces/tabs and recognized
# Unicode spellings may vary. The first and final old-text lines may be
# fragments of content lines; intervening lines must match complete lines.
# Return the original matched bytes so the caller can use the common
# replacement path without normalizing content or translating offsets.
#
# A regular expression could express these alternatives, but combining
# variable whitespace, multiple byte spellings per Unicode token, and
# backtracking would make it difficult to inspect. This parser keeps those
# choices explicit and tracks positions directly in the original bytes.
sub find_relaxed_match {
    my ($content, $old) = @_;
    # A final newline terminates the preceding old-text line; it is not an
    # additional empty line that must match in the content.
    my $old_ends_with_newline = $old =~ /\n\z/;
    # Build a separate token sequence for every old-text line.
    my @old_lines = split(/\n/, $old, -1);
    pop @old_lines if $old_ends_with_newline;
    my @line_tokens = map { &build_relaxed_line_tokens($_) } @old_lines;

    # Consider every byte position within each content line as a possible
    # start, allowing a Unicode token to match inside surrounding text.
    my @starts;
    my $content_line_start = 0;
    while (1) {
	my $content_line_end = index($content, "\n", $content_line_start);
	$content_line_end = length($content) if $content_line_end < 0;
	push @starts, $content_line_start .. $content_line_end;
	last if $content_line_end == length($content);
	$content_line_start = $content_line_end + 1;
    }

    START: for my $start (@starts) {
	my $line_start = $start;
	my $match_start = $start;
	my $match_end;
	for my $line_index (0 .. $#line_tokens) {
	    my $line_end = index($content, "\n", $line_start);
	    $line_end = length($content) if $line_end < 0;
	    my $is_first_line = $line_index == 0;
	    my $is_last_line = $line_index == $#line_tokens;
	    my $require_line_end = !$is_last_line || $old_ends_with_newline;
	    my ($matched_line_start, $matched_line_end) = &match_relaxed_line(
		$content, $line_start, $line_end, $line_tokens[$line_index],
		$is_first_line, $require_line_end);
	    next START if !defined $matched_line_end;
	    $match_start = $matched_line_start if $is_first_line;
	    if (!$is_last_line) {
		next START if $line_end >= length($content);
		$line_start = $line_end + 1;
	    } elsif ($old_ends_with_newline) {
		# Include the required line terminator in the returned matched bytes.
		next START if $line_end >= length($content);
		$match_end = $line_end + 1;
	    } else {
		$match_end = $matched_line_end;
	    }
	}
	if (defined $match_end && $match_end > $match_start) {
	    return substr($content, $match_start, $match_end - $match_start);
	}
    }
    return undef;
}

sub find_pattern_match {
    my ($content, $pattern) = @_;
    return undef if !defined $pattern;
    if ($content =~ /$pattern/sm) {
	return $& if length($&);
    }
    return undef;
}

sub change_file {
    my ($content, $change) = @_;
    
    if (ref($change) ne 'ARRAY') {
	$error = "No changes provided.\n";
	return;
    }

    my ($trailing_newlines) = $content =~ /(\n*)\z/;
    my $original_trailing_newlines = length($trailing_newlines);
    my $synthetic_newline = 0;
    if ($original_trailing_newlines == 0) {
	$content .= "\n";
	$synthetic_newline = 1;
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

	# Try exact, backslash, relaxed, then relaxed-plus-backslash matching.
	my $matched_bytes;
	my $replacement_bytes;
	my $old_bytes = encode_utf8($old);
	if (index($content, $old_bytes) >= 0) {
	    $matched_bytes = $old_bytes;
	    $replacement_bytes = encode_utf8($new);
	} else {
	    for my $case (qw(backslash relaxed relaxed_backslash)) {
		my $tmpold = $old;
		my $tmpnew = $new;
		if ($case eq "backslash" || $case eq "relaxed_backslash") {
		    my $eligible;
		    ($eligible, $tmpold, $tmpnew) =
			&normalize_old_new_backslashes($tmpold, $tmpnew);
		    next if !$eligible;
		}
		my $candidate;
		if ($case eq "backslash") {
		    my $pattern = &build_pattern($tmpold);
		    $candidate = &find_pattern_match($content, $pattern);
		} else {
		    $candidate = &find_relaxed_match($content, $tmpold);
		}
		if (defined $candidate) {
		    $matched_bytes = $candidate;
		    $replacement_bytes = encode_utf8($tmpnew);
		    last;
		}
	    }
	}
	my $match = 0;
	if (defined $matched_bytes) {
	    my $pos = index($content, $matched_bytes);
	    if ($pos >= 0) {
		substr($content, $pos, length($matched_bytes)) = $replacement_bytes;
		$match = 1;
	    }
	}
	if (! $match) {
	    $error .= "Change $i: Existing text not found. Skipping.\n";
	    # Provide diagnostics
	    open TF, ">>$txtfile";
	    print TF "Change $i. Could not find the exact existing text. Please replace the following text manually:\n";
	    print TF "---- Existing text to replace ----\n";
	    print TF encode_utf8($old);
	    printf TF "\n" if ($old !~ /\n$/);
	    print TF "---- End ----\n";
	    print TF "\n";
	    print TF "---- Replacement text ----\n";
	    print TF encode_utf8($new);
	    printf TF "\n" if ($new !~ /\n$/);
	    print TF "---- End ----\n";
	    close(TF);
	    next;
	}
    }
    if ($synthetic_newline) {
	my ($result_trailing_newlines) = $content =~ /(\n*)\z/;
	my $result_trailing_newline_count = length($result_trailing_newlines);
	if ($result_trailing_newline_count > 0 &&
	    $result_trailing_newline_count <= $original_trailing_newlines + 1) {
	    chop $content;
	}
    }

    return $content;
}

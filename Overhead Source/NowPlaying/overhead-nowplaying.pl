# Loads OverheadNowPlaying.dylib into Apple's /usr/bin/perl, which macOS allows to read the
# system Now Playing session. See OverheadNowPlaying.m. Usage: perl overhead-nowplaying.pl <dylib>
use strict;
use warnings;
use DynaLoader;

my $library = shift @ARGV or die "missing library path\n";
my $handle = DynaLoader::dl_load_file($library, 0) or die DynaLoader::dl_error();
my $entry = DynaLoader::dl_find_symbol($handle, "overhead_nowplaying") or die DynaLoader::dl_error();
DynaLoader::dl_install_xsub("main::overhead_nowplaying", $entry);
overhead_nowplaying();

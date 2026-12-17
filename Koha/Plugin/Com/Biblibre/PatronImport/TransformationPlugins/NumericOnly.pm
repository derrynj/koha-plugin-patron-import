package Koha::Plugin::Com::Biblibre::PatronImport::TransformationPlugins::NumericOnly;

use Modern::Perl;

sub transform {
    my ($value) = @_;

    return $value if defined $value && $value =~ /^\d+$/;
    return '';
}

1;

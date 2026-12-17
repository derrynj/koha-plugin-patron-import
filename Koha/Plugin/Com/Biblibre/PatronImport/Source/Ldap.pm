package Koha::Plugin::Com::Biblibre::PatronImport::Source::Ldap;

use Modern::Perl;
use C4::Context;
use Koha::Plugin::Com::Biblibre::PatronImport::Helper::Commons;
use Koha::Plugin::Com::Biblibre::PatronImport::Helper::Mapping;
use YAML;
use Net::LDAP;
use Data::Dumper;

sub in {
    my ($class, $import) = @_;

    my $this = bless( {index => 0, entries => ''}, $class );

    # Connect to ldap server and load ldap entries.
    my $ldap_conf = $import->{config}{setup}{ldap};

    if ( $ldap_conf->{use_koha_conf} ) {
        my $koha_ldap = C4::Context->config('ldapserver');
        # An id attribute on <ldapserver> adds an extra hash level (Bug 28278)
        if ( exists $koha_ldap->{ldapserver} ) {
            $koha_ldap = $koha_ldap->{ldapserver};
        }
        $ldap_conf->{ldap_host}     = $koha_ldap->{hostname};
        $ldap_conf->{ldap_user}     = $koha_ldap->{user};
        $ldap_conf->{ldap_pass}     = $koha_ldap->{pass};
        $ldap_conf->{anonymous_bind} = $koha_ldap->{anonymous_bind} ? 1 : 0;
        $ldap_conf->{search_base} ||= $koha_ldap->{base};
    }

    my $ldap = $this->ldap_bind($ldap_conf);

    my $search_filter = $ldap_conf->{search_filter}
        || '(&(objectClass=user)(objectCategory=person)(!(userAccountControl:1.2.840.113556.1.4.803:=2)))';

    my $mesg = $ldap->search(
        base   => $ldap_conf->{search_base},
        filter => $search_filter
    );

    if ($mesg->{resultCode}) {
        warn "LDAP search failed with status $mesg->{resultCode} - $mesg->{errorMessage}";
        warn Data::Dumper::Dumper $mesg;
    }

    # Set ldap specifics properties for ths object.
    $this->{entries} = $mesg,

    return $this;
}

sub next {
    my $this = shift;
    my $entry = $this->{entries}->entry($this->{index}) or return;
    my $patron = $this->unbless_entry($entry);
    $this->{index}++;
    return process_mapping($patron);
}

sub ldap_bind {
    my ($this, $ldap_conf) = @_;

    my @ssl_opts;
    push @ssl_opts, verify => 'none' if $ldap_conf->{ignore_cert};

    my $ldap = Net::LDAP->new($ldap_conf->{ldap_host}, @ssl_opts) or die "$@";
    if ($ldap_conf->{anonymous_bind}) {
        $ldap->bind;
    } else {
        $ldap->bind( $ldap_conf->{ldap_user}, password => $ldap_conf->{ldap_pass}) or die "$@";
    }

    return $ldap;
}


sub unbless_entry {
    my ($this, $entry) = @_;

    my $data;
    my @attributes = $entry->attributes();
    foreach my $attribute (@attributes) {
        my $value = $entry->get_value($attribute);
        $data->{$attribute} = $value || '';
    }

    return $data;
}

1;

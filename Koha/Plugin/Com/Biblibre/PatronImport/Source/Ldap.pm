package Koha::Plugin::Com::Biblibre::PatronImport::Source::Ldap;

use Modern::Perl;
use C4::Context;
use Koha::Plugin::Com::Biblibre::PatronImport::Helper::Commons;
use Koha::Plugin::Com::Biblibre::PatronImport::Helper::Mapping;
use YAML;
use Net::LDAP;
use Data::Dumper;

my $PAGE_SIZE = 500;

sub in {
    my ($class, $import) = @_;

    my $this = bless( {index => 0, entries => []}, $class );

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

        # With auth_by_bind the <user> element is a bare account name that
        # is never used for binds (users bind as themselves via
        # principal_name). Make a usable bind identity for it.
        if ( !$ldap_conf->{anonymous_bind}
            && $koha_ldap->{auth_by_bind}
            && $koha_ldap->{principal_name}
            && $ldap_conf->{ldap_user} !~ /[@=]/ ) {
            $ldap_conf->{ldap_user} = sprintf( $koha_ldap->{principal_name}, $ldap_conf->{ldap_user} );
        }
    }

    my $ldap = $this->ldap_bind($ldap_conf);

    my $search_filter = $ldap_conf->{search_filter}
        || '(&(objectClass=user)(objectCategory=person)(!(userAccountControl:1.2.840.113556.1.4.803:=2)))';

    # Paged search: AD caps results (default 1000) per query, so page
    # through with the Paged control when available.
    my $page;
    eval {
        require Net::LDAP::Control::Paged;
        Net::LDAP::Control::Paged->import;
        $page = Net::LDAP::Control::Paged->new( size => $PAGE_SIZE );
    };
    warn "Paged LDAP search unavailable ($@), falling back to single search" if $@;

    my @entries;
    while (1) {
        my @controls = $page ? ( $page ) : ();
        my $mesg = $ldap->search(
            base    => $ldap_conf->{search_base},
            filter  => $search_filter,
            control => \@controls,
        );

        if ( $mesg->code ) {
            warn "LDAP search failed: " . $mesg->error;
            warn Data::Dumper::Dumper $mesg;
            last;
        }

        push @entries, $mesg->entries;

        last unless $page;
        my ( $resp ) = $mesg->control( Net::LDAP::Control::Paged->type );
        unless ( defined $resp ) {
            # Server ignored the paging control; results are complete.
            last;
        }
        my $cookie = $resp->cookie;
        last if !defined $cookie || $cookie eq '';
        $page->cookie($cookie);
    }

    # Abandon any unfinished cookie so the server frees its search state.
    if ( $page ) {
        $page->size(0);
        $ldap->search(
            base    => $ldap_conf->{search_base},
            filter  => '(objectClass=*)',
            control => [ $page ],
        );
    }

    # Set ldap specifics properties for ths object.
    $this->{entries} = \@entries;

    return $this;
}

sub next {
    my $this = shift;
    my $entry = $this->{entries}[ $this->{index} ] or return;
    my $patron = $this->unbless_entry($entry);
    $this->{index}++;
    return process_mapping($patron);
}

sub ldap_bind {
    my ($this, $ldap_conf) = @_;

    my @ssl_opts;
    push @ssl_opts, verify => 'none' if $ldap_conf->{ignore_cert};

    my $ldap = Net::LDAP->new($ldap_conf->{ldap_host}, @ssl_opts)
        or die "LDAP connect to $ldap_conf->{ldap_host} failed: $@";

    my $bind;
    if ($ldap_conf->{anonymous_bind}) {
        $bind = $ldap->bind;
    } else {
        $bind = $ldap->bind( $ldap_conf->{ldap_user}, password => $ldap_conf->{ldap_pass} );
    }
    if ($bind->code) {
        die "LDAP bind as $ldap_conf->{ldap_user} failed: " . $bind->error;
    }

    return $ldap;
}


sub unbless_entry {
    my ($this, $entry) = @_;

    my $data;
    my @attributes = $entry->attributes();
    foreach my $attribute (@attributes) {
        my $value = $entry->get_value($attribute);
        $value = '' unless defined $value;
        # Whitespace-only values count as blank
        $value =~ s/^\s+|\s+$//g;
        # Lowercase: mappings from koha-conf/UI are lowercase, while AD
        # returns canonical case (sAMAccountName, physicalDeliveryOfficeName...)
        $data->{ lc $attribute } = $value;
    }

    return $data;
}

1;

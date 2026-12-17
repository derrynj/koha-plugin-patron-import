package Koha::Plugin::Com::Biblibre::PatronImport::Controller::Import;

use Modern::Perl;

use JSON qw( to_json from_json );
use C4::Context;

use Koha::Plugin::Com::Biblibre::PatronImport::Helper::SQL qw( :DEFAULT );
use Koha::Plugin::Com::Biblibre::PatronImport::Helper::CSVConfig qw( :DEFAULT );
use Koha::Plugin::Com::Biblibre::PatronImport::Helper::Plugins;

sub edit {
    my ( $plugin, $params ) = @_;
    my $cgi = $plugin->{'cgi'};

    my $template = $plugin->get_template({ file => 'templates/import/edit.tt' });

    my $op = $cgi->param('op') || '';

    my  $flow_types = [
        { code => 'file-csv', name => 'CSV file'},
        { code => 'ldap', name => 'LDAP connection'},
    ];

    my $available_plugins = Koha::Plugin::Com::Biblibre::PatronImport::Helper::Plugins::get_candidates();

    $template->param(
        import_types => $flow_types,
        supported_eol => SupportedEOL(),
        supported_quote_char => SupportedQuoteChar(),
        supported_sep_char => SupportedSepChar(),
    );

    if ( $op eq 'save' ) {
        my $id = $cgi->param('id');
        my $name = $cgi->param('name');
        my $type = $cgi->param('type');
        my $createonly = $cgi->param('createonly') ? 1 : 0;
        my $match_any = $cgi->param('match_any') ? 1 : 0;
        my $autocardnumber = $cgi->param('autocardnumber');
        my $clear_logs = $cgi->param('clear_log_older_than');
        my $flow_settings = _handle_flow_settings($cgi);

        my @plugins_enabled;
        foreach my $plugin_name ( keys %$available_plugins ) {
            my $plugin_class = $available_plugins->{$plugin_name}{class};
            my $enabled = $cgi->param($plugin_class);

            if ($enabled) {
                push @plugins_enabled, $plugin_class;
            }
        }

        my $values = {
            name => $name,
            type => $type,
            createonly => $createonly,
            match_any => $match_any,
            autocardnumber => $autocardnumber,
            clear_logs => $clear_logs,
            flow_settings => $flow_settings,
            plugins_enabled => join(',', @plugins_enabled)
        };

        if (my $existing = GetFirstFromTable( $plugin->{import_table}, { id => $id } )) {
            UpdateInTable($plugin->{import_table}, $values, { id => $existing->{id} });
            print $cgi->redirect('/cgi-bin/koha/plugins/run.pl?class=Koha%3A%3APlugin%3A%3ACom%3A%3ABiblibre%3A%3APatronImport&method=configure');
            return;
        }

        my $now = DateTime->now();
        $values->{created_on} = $now->ymd() . ' ' . $now->hms;
        InsertInTable($plugin->{import_table}, $values);

        print $cgi->redirect('/cgi-bin/koha/plugins/run.pl?class=Koha%3A%3APlugin%3A%3ACom%3A%3ABiblibre%3A%3APatronImport&method=configure');
    }

    my $id = $cgi->param('id');
    if ( $id ) {
        my $import = GetFirstFromTable($plugin->{import_table}, { id => $id });

        my @plugin_enabled = split(',', $import->{plugins_enabled});
        foreach my $name ( keys %$available_plugins ) {
            if ( grep $_ eq $available_plugins->{ $name }{class}, @plugin_enabled ) {
                $available_plugins->{ $name }{enabled} = 1;
            }
        }

        my $flow_settings = from_json($import->{flow_settings}) if $import->{flow_settings};
        $template->param(
            id => $import->{id},
            name => $import->{name},
            type => $import->{type},
            createonly => $import->{createonly},
            match_any => $import->{match_any},
            autocardnumber => $import->{autocardnumber},
            clear_logs => $import->{clear_logs},
            %{ $flow_settings }
        );
    }

    $template->param(
        available_plugins => $available_plugins
    );

    print $cgi->header(-type => 'text/html', -charset => 'UTF-8', -encoding => 'UTF-8');
    print $template->output();
}

sub delete {
    my ($plugin, $params) = @_;
    my $cgi = $plugin->{'cgi'};

    my $id = $cgi->param('id');
    my $op = $cgi->param('op') || '';

    if ( $op eq 'confirm' ) {
        if (my $existing = GetFirstFromTable( $plugin->{import_table}, { id => $id } )) {
            Delete( $plugin->{import_table}, { id => $existing->{id} });
        }
        print $cgi->redirect('/cgi-bin/koha/plugins/run.pl?class=Koha%3A%3APlugin%3A%3ACom%3A%3ABiblibre%3A%3APatronImport&method=configure');
    }

    my $template = $plugin->get_template({ file => 'templates/import/delete.tt' });

    my $existing = GetFirstFromTable( $plugin->{import_table}, { id => $id } );

    $template->param(
        todelete => $existing,
        id => $id
    );

    print $cgi->header(-type => 'text/html', -charset => 'UTF-8', -encoding => 'UTF-8');
    print $template->output();
}

sub _handle_flow_settings {
    my ( $cgi ) = @_;

    if ( $cgi->param('type') eq 'file-csv' ) {
        return _handle_csv($cgi);
    }

    if ( $cgi->param('type') eq 'ldap' ) {
        return _handle_ldap($cgi);
    }
}

sub _handle_ldap {
    my ( $cgi ) = @_;

    my $settings = {
        use_koha_conf       => $cgi->param('use_koha_conf') ? 1 : 0,
        ldap_host           => $cgi->param('ldap_host') || '',
        anonymous_bind      => $cgi->param('anonymous_bind') ? 1 : 0,
        ignore_cert         => $cgi->param('ignore_cert') ? 1 : 0,
        ldap_user           => $cgi->param('ldap_user') || "",
        ldap_pass           => $cgi->param('ldap_pass') || "",
        search_base         => $cgi->param('search_base') || "",
        search_filter       => $cgi->param('search_filter') || "",
    };

    return to_json($settings);
}

sub _handle_csv {
    my ( $cgi ) = @_;

    my $settings = {
        file_path           => $cgi->param('file_path') || '',
        binary              => $cgi->param('binary') ? 1 : 0,
        eol                 => $cgi->param('eol') || "",
        sep_char            => $cgi->param('sep_char') || "",
        quote_char          => $cgi->param('quote_char') || "",
        empty_is_undef      => $cgi->param('empty_is_undef') ? 1 : 0,
        allow_loose_quotes  => $cgi->param('allow_loose_quotes') ? 1 : 0,
    };

    return to_json($settings);
}

sub import_koha_conf_mappings {
    my ($plugin, $params) = @_;
    my $cgi = $plugin->{cgi};

    my $import_id = $cgi->param('import_id');

    my $koha_ldap = C4::Context->config('ldapserver');
    # An id attribute on <ldapserver> adds an extra hash level (Bug 28278)
    if ( exists $koha_ldap->{ldapserver} ) {
        $koha_ldap = $koha_ldap->{ldapserver};
    }
    my $mapping = $koha_ldap ? $koha_ldap->{mapping} : undef;

    if ( $mapping && ref($mapping) eq 'HASH' ) {
        eval {
            Delete($plugin->{field_mappings_table}, { import_id => $import_id });
            Delete($plugin->{default_values_table}, { import_id => $import_id });

            my $existing_matching_points =
                GetFromTable($plugin->{matching_points_table}, { import_id => $import_id });

            while ( my ($koha_field, $attrs) = each %$mapping ) {
                next if $koha_field eq 'password';

                my $source = $attrs->{is} // '';
                my $fixed  = $attrs->{content} // '';

                if ( $source ne '' ) {
                    InsertInTable($plugin->{field_mappings_table}, {
                        import_id   => $import_id,
                        source      => lc $source,
                        destination => $koha_field,
                    });
                }
                elsif ( $fixed ne '' ) {
                    InsertInTable($plugin->{default_values_table}, {
                        import_id  => $import_id,
                        koha_field => $koha_field,
                        value      => $fixed,
                    });
                }

                unless ( @$existing_matching_points ) {
                    if ( $koha_field eq 'userid' or $koha_field eq 'cardnumber' ) {
                        InsertInTable($plugin->{matching_points_table}, {
                            import_id => $import_id,
                            field     => $koha_field,
                        });
                    }
                }
            }
        };
        if ( my $error = $@ ) {
            warn "import_koha_conf_mappings failed: $error";
        }
    }

    print $cgi->redirect(
        '/cgi-bin/koha/plugins/run.pl?class=Koha%3A%3APlugin%3A%3ACom%3A%3ABiblibre%3A%3APatronImport'
        . '&method=editfieldmappings&import_id=' . $import_id );
}

sub run {
    my ($plugin, $params) = @_;
    my $cgi = $plugin->{cgi};

    my $import_id = int( $cgi->param('import_id') || 0 );
    my $dry_run   = $cgi->param('dry_run') ? 1 : 0;
    return unless $import_id;

    my $dbh = C4::Context->dbh;

    # If a run is already in progress for this import, just go watch it.
    my ($in_progress_id) = $dbh->selectrow_array(
        "SELECT MAX(id) FROM $plugin->{runs_table} WHERE import_id=? AND end IS NULL",
        undef, $import_id );
    if ( $in_progress_id ) {
        print $cgi->redirect(
            '/cgi-bin/koha/plugins/run.pl?class=Koha%3A%3APlugin%3A%3ACom%3A%3ABiblibre%3A%3APatronImport'
            . "&method=runlogs&id=$in_progress_id" );
        return;
    }

    # Spawn lock: rapid double-clicks or a cron/UI overlap must not start
    # two runs for the same import.
    my ($got_lock) = $dbh->selectrow_array(
        "SELECT GET_LOCK(?, 0)", undef, "patronimport_run_$import_id" );
    unless ( $got_lock ) {
        print $cgi->redirect(
            '/cgi-bin/koha/plugins/run.pl?class=Koha%3A%3APlugin%3A%3ACom%3A%3ABiblibre%3A%3APatronImport'
            . '&method=showruns&import_id=' . $import_id );
        return;
    }

    my ($last_run_id) = $dbh->selectrow_array(
        "SELECT MAX(id) FROM $plugin->{runs_table}" );
    $last_run_id ||= 0;

    # Spawn the cron runner detached: it manages its own DB connection,
    # so the web request returns immediately and the user watches the
    # run's Logs page (auto-refreshing) while it works.
    my $pluginsdir = C4::Context->config('pluginsdir');
    my @dirs = ref $pluginsdir eq 'ARRAY' ? @$pluginsdir : ( $pluginsdir );
    my $class_path = join( '/', split( '::', $plugin->{class} ) );
    my $cron;
    foreach my $dir ( @dirs ) {
        my $candidate = "$dir/$class_path/cron/run-import.pl";
        if ( -f $candidate ) { $cron = $candidate; last; }
    }
    unless ( $cron ) {
        warn "PatronImport cron script not found for $plugin->{class}";
        print $cgi->redirect(
            '/cgi-bin/koha/plugins/run.pl?class=Koha%3A%3APlugin%3A%3ACom%3A%3ABiblibre%3A%3APatronImport'
            . '&method=showruns&import_id=' . $import_id );
        return;
    }

    my $koha_conf = $ENV{KOHA_CONF} || '/etc/koha/sites/library/koha-conf.xml';
    my @flags;
    push @flags, '--dry-run' if $dry_run;
    push @flags, '--info-logs', '--success-log';
    my $cmd = "/usr/bin/env KOHA_CONF=$koha_conf "
            . "PERL5LIB=/usr/share/koha/lib:" . join( ':', @dirs ) . " "
            . "/usr/bin/perl $cron -i $import_id @flags"
            . " > /dev/null 2>&1 &";
    system("( $cmd )");

    # Wait briefly for the background process to register its run row
    my $run_id;
    for ( 1 .. 40 ) {
        select( undef, undef, undef, 0.25 );
        ($run_id) = $dbh->selectrow_array(
            "SELECT MAX(id) FROM $plugin->{runs_table} WHERE id > ?",
            undef, $last_run_id );
        last if $run_id;
    }

    # Release the spawn lock
    $dbh->do( "SELECT RELEASE_LOCK(?)", undef, "patronimport_run_$import_id" );

    if ( $run_id ) {
        print $cgi->redirect(
            '/cgi-bin/koha/plugins/run.pl?class=Koha%3A%3APlugin%3A%3ACom%3A%3ABiblibre%3A%3APatronImport'
            . "&method=runlogs&id=$run_id" );
        return;
    }

    # Fallback: the (refreshing) runs list if the run row isn't there yet
    print $cgi->redirect(
        '/cgi-bin/koha/plugins/run.pl?class=Koha%3A%3APlugin%3A%3ACom%3A%3ABiblibre%3A%3APatronImport'
        . '&method=showruns&import_id=' . $import_id );
}

1;

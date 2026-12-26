/* -*- Mode: vala; tab-width: 4; indent-tabs-mode: nil; c-basic-offset: 4 -*-
 *
 * Copyright © 2014 Nikhar Agrawal
 * Copyright © 2014-2026 libgnome-games-support Contributors
 *
 * This file is part of libgnome-games-support.
 *
 * libgnome-games-support is free software: you can redistribute it and/or modify
 * it under the terms of the GNU Lesser General Public License as published by
 * the Free Software Foundation, either version 3 of the License, or
 * (at your option) any later version.
 *
 * libgnome-games-support is distributed in the hope that it will be useful,
 * but WITHOUT ANY WARRANTY; without even the implied warranty of
 * MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
 * GNU Lesser General Public License for more details.
 *
 * You should have received a copy of the GNU Lesser General Public License
 * along with libgnome-games-support.  If not, see <http://www.gnu.org/licenses/>.
 */

namespace Games {
namespace Scores {

private const string DIALOG_STYLE = """
dialog.scores columnview {
    background: transparent;
}

dialog.scores columnview header button,
dialog.scores columnview row cell {
    padding-left: 12px;
    padding-right: 12px;
}

.score-margin {
    margin-top: 3px;
}
""";

private class Dialog : Adw.Dialog
{
    private Context context;
    private Category? active_category = null;
    private ListStore? score_model = null;

    private Adw.ToolbarView toolbar;
    private Adw.HeaderBar headerbar;
    private Gtk.DropDown? drop_down = null;
    private Gtk.ColumnView? score_view;
    private Gtk.ColumnViewColumn? rank_column;
    private Gtk.ColumnViewColumn? score_column;
    private Gtk.ColumnViewColumn? player_column;
    private Category[] categories;

    private Style scores_style;
    private string? score_type;
    private string category_type;

    public AddScoreAction action { get; set; default = AddScoreAction.NONE; }

    public signal void trigger_close ();

    public Dialog (Context context,
                   string category_type,
                   Style style,
                   Category? current_cat,
                   string icon_name,
                   string? score_type)
    {
        this.context = context;
        this.category_type = category_type;

        toolbar = new Adw.ToolbarView ();
        headerbar = new Adw.HeaderBar ();
        set_child (toolbar);
        toolbar.add_top_bar (headerbar);
        set_content_width (400);
        set_content_height (500);

        if (!context.has_scores ())
        {
            /* Empty State */
            set_title (_("No scores yet"));

            Adw.StatusPage status_page = new Adw.StatusPage ();
            toolbar.set_content (status_page);
            status_page.set_icon_name (icon_name + "-symbolic");
            status_page.set_description (_("Play some games and your scores will show up here."));
            status_page.add_css_class ("dim-label");

            return;
        }

        var delete_button = new Gtk.Button.from_icon_name ("user-trash-symbolic");
        delete_button.tooltip_text = _("Clear Scores…");
        delete_button.clicked.connect (show_clear_scores_dialog);
        headerbar.pack_start (delete_button);

        scores_style = style;

        categories = context.get_categories ();
        active_category = current_cat;

        add_css_class ("scores");

        if (active_category == null)
            active_category = new Category (categories[0].key, categories[0].name);

        if (scores_style == Style.POINTS_GREATER_IS_BETTER || scores_style == Style.POINTS_LESS_IS_BETTER)
            this.score_type = _("Score");
        else
            this.score_type = _("Time");

        if (score_type != null)
            this.score_type = score_type;

        /* Decide what the title should be */
        if (categories.length == 1)
        {
            active_category = categories[0];
            /* Translators: %1$s is the category type, %2$s is the category (e.g. "Level: 1") */
            set_title (_("%1$s: %2$s").printf (category_type, active_category.name));
        }
        else
        {
            drop_down = new Gtk.DropDown.from_strings (category_names (categories));
            var list_factory = drop_down.get_factory ();
            var button_factory = new Gtk.SignalListItemFactory ();

            button_factory.setup.connect ((factory, object) => {
                unowned var list_item = object as Gtk.ListItem;

                list_item.child = new Gtk.Label (null) {
                    ellipsize = Pango.EllipsizeMode.END,
                    xalign = 0
                };
            });
            button_factory.bind.connect (drop_down_button_cb);

            drop_down.set_factory (button_factory);
            drop_down.set_list_factory (list_factory);

            for (int i = 0; i != categories.length; i++)
            {
                var category = categories[i];
                if (category.key == active_category.key)
                    drop_down.set_selected (i);
            }

            drop_down.notify["selected"].connect (drop_down_selected_cb);

            unowned var popover = drop_down.get_last_child () as Gtk.Popover;
            popover.halign = Gtk.Align.CENTER;

            headerbar.set_title_widget (drop_down);
        }

        /* Add the data to the dialog */
        var scroll = new Gtk.ScrolledWindow ();
        score_view = new Gtk.ColumnView (null);
        score_view.set_reorderable (false);
        score_view.set_tab_behavior (ITEM);
        setup_columns ();
        load_scores_for_category (active_category);
        scroll.set_child (score_view);
        toolbar.set_content (scroll);
        if (drop_down != null)
            this.focus_widget = drop_down;
        else
            this.focus_widget = score_view;
    }

    private void drop_down_selected_cb ()
    {
        var selected_index = drop_down.get_selected ();
        if (selected_index != -1)
            load_scores_for_category (categories[selected_index]);
    }

    private void drop_down_button_cb (Gtk.SignalListItemFactory factory, Object object)
    {
        unowned var list_item = object as Gtk.ListItem;
        unowned var string_object = list_item.item as Gtk.StringObject;
        unowned var label = list_item.child as Gtk.Label;

        /* Translators: %1$s is the category type, %2$s is the category (e.g. "Level: 1") */
        label.label = _("%1$s: %2$s").printf (category_type, string_object.@string);
    }

    /* load names of all categories into a string array */
    private string[] category_names (Category[] categories)
    {
        string[] categories_array = {};

        foreach (var cat in categories) { categories_array += cat.name; }

        return categories_array;
    }

    private void load_scores_for_category (Category category)
    {
        score_model.remove_all ();
        var best_n_scores = context.get_high_scores (category);
        foreach (var score in best_n_scores)
            score_model.append (score);

        /* Figure out how wide the score column should be */
        long largest_number;

        if (scores_style == Style.POINTS_GREATER_IS_BETTER || scores_style == Style.TIME_GREATER_IS_BETTER)
            largest_number = best_n_scores[0].score;
        else
            largest_number = best_n_scores[best_n_scores.length - 1].score;

        string longest_string;

        if (scores_style == Style.POINTS_GREATER_IS_BETTER || scores_style == Style.POINTS_LESS_IS_BETTER)
        {
            longest_string = "%'ld".printf (largest_number);
        }
        else
        {
            if (largest_number >= 60)
                /* Make it 99s because the biggest score could have single digit seconds. */
                longest_string = "%ldm 99s".printf (largest_number / 60);
            else
                longest_string = "%lds".printf (largest_number);
        }

        var label = new Gtk.Inscription (null);
        label.add_css_class ("numeric");
        label.min_chars = longest_string.char_count ();

        int width;
        label.measure (Gtk.Orientation.HORIZONTAL, -1, null, out width, null, null);

        score_column.set_fixed_width (int.max (width + 24, 102)); /* Add 24 because we have 12px padding on each side */

        score_view.scroll_to (0, null, Gtk.ListScrollFlags.NONE, null);
        active_category = category;
    }

    private void setup_columns ()
    {
        set_up_rank_column ();
        set_up_score_column ();
        set_up_player_column ();
        score_view.append_column (rank_column);
        score_view.append_column (score_column);
        score_view.append_column (player_column);
        player_column.set_expand (true);
        player_column.set_fixed_width (180);

        score_model = new ListStore (typeof (Score));
        var sort_model = new Gtk.SortListModel (score_model, score_view.sorter);
        score_view.model = new Gtk.NoSelection (sort_model);
        score_view.sort_by_column (rank_column, Gtk.SortType.DESCENDING);

        score_view.sorter.changed.connect (() => {
            /* Scroll to top when resorting */
            score_view.scroll_to (0, null, Gtk.ListScrollFlags.FOCUS, null);
        });
    }

    private void set_up_rank_column () {
        var factory = new Gtk.SignalListItemFactory ();
        var sorter = new Gtk.MultiSorter ();

        factory.setup.connect ((factory, object) => {
            unowned var list_item = object as Gtk.ListItem;
            var label = new Gtk.Inscription (null);

            label.add_css_class ("caption");
            label.add_css_class ("numeric");
            label.margin_start = 6;
            label.text_overflow = Gtk.InscriptionOverflow.ELLIPSIZE_END;
            list_item.child = label;
        });
        factory.bind.connect ((factory, object) => {
            unowned var list_item = object as Gtk.ListItem;
            unowned var label = list_item.child as Gtk.Inscription;
            unowned var score = list_item.item as Score;

            label.text = score.rank.to_string ();
        });

        if (scores_style == Style.POINTS_GREATER_IS_BETTER || scores_style == Style.TIME_GREATER_IS_BETTER)
            sorter.append (new Gtk.CustomSorter ((CompareDataFunc<Score>) Score.rank_greater_sorter));
        else
            sorter.append (new Gtk.CustomSorter ((CompareDataFunc<Score>) Score.rank_less_sorter));

        rank_column = new Gtk.ColumnViewColumn (_("Rank"), factory);
        rank_column.sorter = sorter;
    }

    private void set_up_score_column () {
        var factory = new Gtk.SignalListItemFactory ();

        factory.setup.connect ((factory, object) => {
            unowned var list_item = object as Gtk.ListItem;
            var label = new Gtk.Inscription (null);
            label.add_css_class ("numeric");

            list_item.child = label;
        });
        if (scores_style == Style.POINTS_GREATER_IS_BETTER || scores_style == Style.POINTS_LESS_IS_BETTER)
        {
            factory.bind.connect ((factory, object) => {
                unowned var list_item = object as Gtk.ListItem;
                unowned var label = list_item.child as Gtk.Inscription;
                unowned var score = list_item.item as Score;

                label.text_overflow = Gtk.InscriptionOverflow.ELLIPSIZE_END;
                label.text = "%'ld".printf (score.score);
            });
        }
        else
        {
            factory.bind.connect ((factory, object) => {
                unowned var list_item = object as Gtk.ListItem;
                unowned var label = list_item.child as Gtk.Inscription;
                unowned var score = list_item.item as Score;

                if (score.score >= 60)
                    label.text = "%ldm %lds".printf (score.score / 60, score.score % 60);
                else
                    label.text = "%lds".printf (score.score);
            });
        }

        score_column = new Gtk.ColumnViewColumn (score_type, factory);
        score_column.sorter = rank_column.sorter;
    }

    private void set_up_player_column () {
        var factory = new Gtk.SignalListItemFactory ();

        factory.setup.connect ((factory, object) => {
            unowned var list_item = object as Gtk.ListItem;
            var label = new Gtk.Inscription (null);

            label.has_tooltip = true;
            label.text_overflow = Gtk.InscriptionOverflow.ELLIPSIZE_END;

            list_item.child = label;
        });

        factory.bind.connect ((factory, object) => {
            unowned var list_item = object as Gtk.ListItem;
            unowned var score = list_item.item as Score;
            unowned var label = list_item.child as Gtk.Inscription;

            label.text = score.user;
            label.query_tooltip.connect ((x, y, keyboard_tooltip, tooltip) => {
                tooltip.set_text ("%s\n%s\n%s".printf (
                    score.user, score.get_user_extra_info (), new DateTime.from_unix_utc (score.time).format ("%x")
                ));
                return true;
            });
        });

        uint query_tooltip_id = Signal.lookup ("query-tooltip", Type.from_name ("GtkWidget"));

        factory.unbind.connect ((factory, object) => {
            unowned var list_item = object as Gtk.ListItem;

            SignalHandler.disconnect_matched (list_item.child,
                                              SignalMatchType.ID,
                                              query_tooltip_id,
                                              0,
                                              null,
                                              null,
                                              null);
        });

        player_column = new Gtk.ColumnViewColumn (_("Player"), factory);
    }

    private async void show_clear_scores_dialog ()
    {
        var dialog = new Adw.AlertDialog (
            _("Clear All Scores?"),
            _("This will clear every score for every layout.")
        );
        dialog.default_response = "cancel";
        dialog.add_response ("cancel", _("_Cancel"));
        dialog.add_response ("clear", _("Clear All"));
        dialog.set_response_appearance ("clear", Adw.ResponseAppearance.DESTRUCTIVE);

        var response = yield dialog.choose (this, null);
        if (response == "clear")
        {
            trigger_close ();
            context.delete_scores.begin ((obj, res) => {
                try
                {
                    context.delete_scores.end (res);
                }
                catch (Error e)
                {
                    warning ("Failed to delete scores: %s", e.message);
                }
            });
        }
    }
}

private class NewScoreDialog : Adw.AlertDialog
{
    private Score new_score;

    public NewScoreDialog (Context context,
                           string category_type,
                           Style style,
                           Score new_score,
                           Category category,
                           bool action_buttons)
    {
        this.new_score = new_score;

        string new_score_or_time = "";
        string best_string;

        if (style == Style.POINTS_GREATER_IS_BETTER || style == Style.POINTS_LESS_IS_BETTER)
        {
            /* Translators: %1$s is the category type, %2$s is the category (e.g. "New Score for Level: 1") */
            new_score_or_time = _("New Score for %1$s: %2$s").printf (category_type, category.name);
            best_string = _("High Score");
        }
        else
        {
            /* Translators: %1$s is the category type, %2$s is the category (e.g. "New Time for Level: 1") */
            new_score_or_time = _("New Time for %1$s: %2$s").printf (category_type, category.name);
            best_string = _("Best Time");
        }

        heading = _("Congratulations!");
        body = new_score_or_time;

        var scores_box = new Gtk.Box (Gtk.Orientation.VERTICAL, 9);
        extra_child = scores_box;
        scores_box.parent.add_css_class ("score-margin");

        var new_score_group = new Adw.PreferencesGroup ();
        scores_box.append (new_score_group);

        var scores = context.get_high_scores (category);

        foreach (var score in scores)
        {
            if (score == new_score)
            {
                new_score = score;
                break;
            }
        }

        string properties = get_property_string (_("Rank"), new_score.rank.to_string ());

        var new_score_row = new Adw.ActionRow () {
            title = get_score_string (new_score.score, style),
            subtitle = properties,
        };
        new_score_group.add (new_score_row);

        var name_row = new Adw.EntryRow () {
            title = _("Name"),
            text = new_score.user,
        };
        name_row.changed.connect (() => {
            context.update_score_name (new_score, category, name_row.get_text ());
            new_score.user = name_row.get_text ();
        });
        new_score_group.add (name_row);

        var high_score_group = new Adw.PreferencesGroup ();
        high_score_group.title = best_string;
        scores_box.append (high_score_group);

        var high_score = scores[0];
        var high_score_row = new Adw.ActionRow () {
            title = get_score_string (high_score.score, style),
            subtitle = high_score.user,
        };
        high_score_group.add (high_score_row);

        if (action_buttons)
        {
            add_response ("new-game", _("_New Game"));
            add_response ("save", _("_Save"));
            add_response ("quit", _("_Quit"));

            this.set_response_appearance ("new-game", Adw.ResponseAppearance.SUGGESTED);
            this.set_response_appearance ("quit", Adw.ResponseAppearance.DESTRUCTIVE);
            default_response = "new-game";
        }
        else
        {
            add_response ("save", _("_Save"));
            default_response = "save";
        }

        close_response = "save";
        prefer_wide_layout = true;
    }

    public async AddScoreAction choose_action (Gtk.Window window, Cancellable? cancellable)
    {
        switch (yield choose (window, cancellable)) {
            case "save":
                return AddScoreAction.NONE;
            case "new-game":
                return AddScoreAction.NEW_GAME;
            case "quit":
                return AddScoreAction.QUIT;
        };

        return AddScoreAction.NONE;
    }

    private string get_score_string (long score, Style style)
    {
        if (style == Style.POINTS_GREATER_IS_BETTER || style == Style.POINTS_LESS_IS_BETTER)
        {
            return "%'ld".printf (score);
        }
        else
        {
            if (score >= 60)
                return "%ldm %lds".printf (score / 60, score % 60);
            else
                return "%lds".printf (score);
        }
    }

    private string get_property_string (string type, string value)
    {
        /* Translators: %1$s is the score's property type, %2$s is the property (e.g. "Rank: 2") */
        return _("%1$s: %2$s").printf (type, value);
    }
}

} /* namespace Scores */
} /* namespace Games */

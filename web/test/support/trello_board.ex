defmodule TrelloBoard do
  @moduledoc false
  # A made-up Trello board export, shaped as the board menu's "Export as
  # JSON" writes it, with the fields the adapter reads and a few it does
  # not.

  def json, do: Jason.encode!(board())

  def board do
    %{
      "id" => "b0000000000000000000kit",
      "name" => "Kitchen",
      "desc" => "Renovate before spring.",
      "closed" => false,
      "url" => "https://trello.marskal.example/b/kit/kitchen",
      "shortUrl" => "https://trello.marskal.example/b/kit",
      "prefs" => %{"background" => "blue", "cardCovers" => true},
      "labelNames" => %{"red" => "Urgent", "green" => ""},
      "labels" => [
        %{"id" => "lab-urgent", "name" => "Urgent", "color" => "red"},
        %{"id" => "lab-green", "name" => "", "color" => "green"},
        %{"id" => "lab-sky", "name" => "", "color" => "sky_light"},
        %{"id" => "lab-urgent2", "name" => "urgent", "color" => "orange"},
        %{"id" => "lab-yellow", "name" => "", "color" => "yellow"},
        %{"id" => "lab-none", "name" => "", "color" => nil}
      ],
      "lists" => [
        %{"id" => "list-doing", "name" => "Doing", "closed" => false, "pos" => 32_768},
        %{"id" => "list-ideas", "name" => "Ideas", "closed" => false, "pos" => 16_384},
        %{"id" => "list-done", "name" => "Done", "closed" => false, "pos" => 49_152},
        %{"id" => "list-old", "name" => "Old ideas", "closed" => true, "pos" => 65_536}
      ],
      "members" => [
        %{"id" => "mem-ada", "fullName" => "Ada Lovelace", "username" => "ada"}
      ],
      "customFields" => [
        %{"id" => "cf-budget", "name" => "Budget", "type" => "number"},
        %{
          "id" => "cf-room",
          "name" => "Room",
          "type" => "list",
          "options" => [%{"id" => "opt-k", "value" => %{"text" => "Kitchen"}}]
        }
      ],
      "cards" => [
        %{
          "id" => "card-tiles",
          "name" => "Pick tiles",
          "desc" => "Matte, not glossy.",
          "idList" => "list-ideas",
          "pos" => 2,
          "closed" => false,
          "dueComplete" => false,
          "due" => "2027-01-10T16:00:00.000Z",
          "start" => "2027-01-03T08:00:00.000Z",
          "idLabels" => ["lab-urgent", "lab-green", "lab-urgent2"],
          "idChecklists" => ["cl-tiles"],
          "idMembers" => ["mem-ada"],
          "shortUrl" => "https://trello.marskal.example/c/tiles",
          "attachments" => [
            %{
              "id" => "att-cat",
              "name" => "Catalogue",
              "url" => "https://tiles.marskal.example/catalogue",
              "isUpload" => false
            }
          ],
          "customFieldItems" => [
            %{"idCustomField" => "cf-budget", "value" => %{"number" => "1200"}},
            %{"idCustomField" => "cf-room", "idValue" => "opt-k"}
          ],
          "dateLastActivity" => "2026-12-01T10:00:00.000Z"
        },
        %{
          "id" => "card-measure",
          "name" => "Measure walls",
          "desc" => "",
          "idList" => "list-ideas",
          "pos" => 1,
          "closed" => false,
          "dueComplete" => false,
          "idLabels" => ["lab-sky"],
          "dateLastActivity" => "2026-11-20T10:00:00.000Z"
        },
        %{
          "id" => "card-plumber",
          "name" => "Call plumber",
          "desc" => "",
          "idList" => "list-doing",
          "pos" => 1,
          "closed" => false,
          "dueComplete" => false,
          "idLabels" => [],
          "attachments" => [
            %{
              "id" => "att-photo",
              "name" => "sink.jpg",
              "url" => "https://trello.marskal.example/attachments/sink.jpg",
              "isUpload" => true
            },
            %{
              "id" => "att-quote",
              "name" => "Quote",
              "url" => "https://plumber.marskal.example/quote",
              "isUpload" => false
            },
            %{
              "id" => "att-bad",
              "name" => "Bad",
              "url" => "javascript:alert(1)",
              "isUpload" => false
            }
          ],
          "dateLastActivity" => "2026-12-02T10:00:00.000Z"
        },
        %{
          "id" => "card-cabinets",
          "name" => "Order cabinets",
          "idList" => "list-done",
          "pos" => 1,
          "closed" => false,
          "dueComplete" => true,
          "due" => "2026-12-05T16:00:00.000Z",
          "dateLastActivity" => "2026-12-06T10:00:00.000Z"
        },
        %{
          "id" => "card-fridge",
          "name" => "Sell old fridge",
          "idList" => "list-doing",
          "pos" => 2,
          "closed" => true,
          "dueComplete" => false,
          "dateLastActivity" => "2026-12-08T10:00:00.000Z"
        },
        %{
          "id" => "card-paint",
          "name" => "Paint the ceiling green",
          "idList" => "list-old",
          "pos" => 1,
          "closed" => false,
          "dueComplete" => false,
          "dateLastActivity" => "2026-10-01T10:00:00.000Z"
        },
        %{
          "id" => "card-template",
          "name" => "Weekly site visit",
          "idList" => "list-doing",
          "pos" => 3,
          "closed" => false,
          "dueComplete" => false,
          "isTemplate" => true
        }
      ],
      "checklists" => [
        %{
          "id" => "cl-tiles",
          "name" => "Checklist",
          "idCard" => "card-tiles",
          "pos" => 1,
          "checkItems" => [
            %{"id" => "it-order", "name" => "Order samples", "state" => "incomplete", "pos" => 2},
            %{"id" => "it-shop", "name" => "Visit the shop", "state" => "complete", "pos" => 1}
          ]
        },
        %{
          "id" => "cl-after",
          "name" => "After",
          "idCard" => "card-plumber",
          "pos" => 2,
          "checkItems" => [
            %{"id" => "it-pay", "name" => "Pay the invoice", "state" => "incomplete", "pos" => 1}
          ]
        },
        %{
          "id" => "cl-before",
          "name" => "Before",
          "idCard" => "card-plumber",
          "pos" => 1,
          "checkItems" => [
            %{
              "id" => "it-water",
              "name" => "Turn off the water",
              "state" => "complete",
              "pos" => 1,
              "due" => "2026-12-03T07:00:00.000Z"
            }
          ]
        }
      ],
      "actions" => [
        %{
          "type" => "commentCard",
          "date" => "2026-12-02T09:00:00.000Z",
          "data" => %{"text" => "The shop closes at five.", "card" => %{"id" => "card-tiles"}},
          "memberCreator" => %{"fullName" => "Ada Lovelace"}
        },
        %{
          "type" => "commentCard",
          "date" => "2026-12-01T09:00:00.000Z",
          "data" => %{"text" => "Ask about grout too.", "card" => %{"id" => "card-tiles"}},
          "memberCreator" => %{"fullName" => "Ada Lovelace"}
        },
        %{
          "type" => "updateCard",
          "date" => "2026-12-05T15:30:00.000Z",
          "data" => %{
            "card" => %{"id" => "card-cabinets", "dueComplete" => true},
            "old" => %{"dueComplete" => false}
          }
        },
        %{
          "type" => "updateCard",
          "date" => "2026-12-07T12:00:00.000Z",
          "data" => %{
            "card" => %{"id" => "card-fridge", "closed" => true},
            "old" => %{"closed" => false}
          }
        },
        %{"type" => "createBoard", "date" => "2026-10-01T09:00:00.000Z", "data" => %{}}
      ]
    }
  end
end

# frozen_string_literal: true

Sequel.migration do
  change do
    alter_table(:generated_functions) do
      add_column :developer_identity, String, text: true
      add_column :review_verdict, String, text: true
    end
  end
end
